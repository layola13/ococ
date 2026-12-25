(* Phase 159: Duck_db.integrity_check_file -- the
   PRAGMA integrity_check analogue for .duck files,
   exposed for the standalone duck CLI/daemon recovery
   family.  Before this phase a corrupt segment was
   invisible until first touch and a corrupt journal
   frame failed the whole load with no structured
   report; there was no entry point that walked every
   frame/segment/index/journal frame and reported
   where the damage is without modifying the file.
   The check never throws on a readable file: damage
   is a report (sqlite shape: ["ok"] or one line per
   issue), only an unreadable path is an [Io_error].
   A torn journal tail stays phase-42 semantics (not
   corruption, reported as dropped bytes).  No format
   change (DUCKDB7).  Synthetic data only. *)

open Ocaml_opencode_lib
module D = Duck_db

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let die = function Ok x -> x | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let file_bytes path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_bytes path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

(* flip one byte inside the first occurrence of [needle] *)
let flip_in path needle =
  let data = Bytes.of_string (file_bytes path) in
  let n = String.length needle in
  let rec find i =
    if i + n > Bytes.length data then
      failwith ("needle not found: " ^ needle)
    else if Bytes.sub_string data i n = needle then i
    else find (i + 1)
  in
  let at = find 0 + (n / 2) in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 0xff));
  write_bytes path (Bytes.unsafe_to_string data);
  at

let copy src dst = write_bytes dst (file_bytes src)

(* alpha 2500 rows (3 segments) + beta 10 rows, both
   indexed; snapshot save, then a journal append of
   one alpha row and one beta row *)
let build path =
  let db = D.open_db () in
  die (D.create_table db "alpha" [ "id"; "body" ]);
  die (D.create_table db "beta" [ "id"; "body" ]);
  die (D.create_index db "alpha" "id");
  die (D.create_index db "beta" "id");
  for i = 0 to 2499 do
    die
      (D.insert db "alpha"
         [ D.Int (Int64.of_int i);
           D.Text (Printf.sprintf "alpha-%06d-xxxxxxxx" i) ])
  done;
  for i = 0 to 9 do
    die
      (D.insert db "beta"
         [ D.Int (Int64.of_int i);
           D.Text (Printf.sprintf "beta-%06d-yyyyyyyy" i) ])
  done;
  die (D.save db path);
  let db = die (D.load path) in
  die
    (D.insert db "alpha"
       [ D.Int 9999L; D.Text "journal-alpha-row-zzzz" ]);
  die
    (D.insert db "beta"
       [ D.Int 999L; D.Text "journal-beta-row-zzzz" ]);
  die (D.save db path)

let report path =
  match D.integrity_check_file path with
  | Ok r -> r
  | Error e -> failwith e.D.message

let () =
  let dir = temp_dir "duck_phase159" in
  let path = Filename.concat dir "db.duck" in
  build path;
  let healthy = file_bytes path in
  (* healthy file: ok report, full counts, sqlite shape *)
  let r = report path in
  check "healthy ok" (r.D.ir_ok && r.D.ir_issues = []);
  check "healthy format/bytes"
    (r.D.ir_format = 7
    && r.D.ir_file_bytes = String.length healthy);
  check "healthy tables/rows"
    (r.D.ir_tables = 2 && r.D.ir_rows = 2512);
  check "healthy segments/indexes/journal"
    (r.D.ir_segments_checked = 4
    && r.D.ir_indexes_checked = 2
    && r.D.ir_journal_frames >= 1
    && r.D.ir_torn_tail_bytes = 0);
  check "healthy lines are sqlite ok"
    (D.integrity_report_to_lines r = [ "ok" ]);
  check "healthy file untouched" (file_bytes path = healthy);
  (* corrupt one alpha segment payload byte: load is
     lazy-ok, beta still reads, alpha touch fails;
     integrity reports exactly that segment and still
     checks everything else, file untouched *)
  let p2 = Filename.concat dir "seg.duck" in
  copy path p2;
  let at = flip_in p2 "alpha-000123-xxxxxxxx" in
  let before = file_bytes p2 in
  let db = die (D.load p2) in
  check "corrupt segment load lazy, beta reads"
    (match D.select_all db "beta" with
     | Ok rows -> List.length rows = 11
     | Error _ -> false);
  check "corrupt segment alpha touch fails"
    (match D.select_all db "alpha" with
     | Ok _ -> false
     | Error _ -> true);
  let r = report p2 in
  check "segment report not ok, one issue"
    ((not r.D.ir_ok) && List.length r.D.ir_issues = 1);
  (match r.D.ir_issues with
   | [ issue ] ->
       check "segment issue located"
         (issue.D.ii_kind = D.Corrupt_file
         && issue.D.ii_table = Some "alpha"
         && issue.D.ii_segment = Some 0
         && issue.D.ii_offset <= at
         && at < issue.D.ii_offset + 4_500_000)
   | _ -> check "segment issue located" false);
  check "segment report still full counts"
    (r.D.ir_segments_checked = 4
    && r.D.ir_indexes_checked = 2
    && r.D.ir_journal_frames >= 1);
  check "segment lines not ok"
    (match D.integrity_report_to_lines r with
     | [ line ] -> line <> "ok" && String.length line > 0
     | _ -> false);
  check "corrupt file untouched by check"
    (file_bytes p2 = before);
  (* two corrupt segments: both reported, no early stop *)
  let p3 = Filename.concat dir "two.duck" in
  copy path p3;
  ignore (flip_in p3 "alpha-001500-xxxxxxxx");
  ignore (flip_in p3 "beta-000005-yyyyyyyy");
  let r = report p3 in
  check "two segment issues reported"
    ((not r.D.ir_ok)
    && List.length r.D.ir_issues = 2
    && List.exists
         (fun i -> i.D.ii_table = Some "alpha")
         r.D.ir_issues
    && List.exists
         (fun i -> i.D.ii_table = Some "beta")
         r.D.ir_issues);
  (* corrupt journal frame: whole load fails, but the
     report locates the frame and still checks the
     snapshot segments/indexes *)
  let p4 = Filename.concat dir "journal.duck" in
  copy path p4;
  ignore (flip_in p4 "journal-beta-row-zzzz");
  check "corrupt journal load fails whole"
    (match D.load p4 with Ok _ -> false | Error _ -> true);
  let r = report p4 in
  check "journal report one corrupt issue"
    ((not r.D.ir_ok)
    && List.length r.D.ir_issues = 1
    && (List.hd r.D.ir_issues).D.ii_kind = D.Corrupt_file
    && (List.hd r.D.ir_issues).D.ii_offset > 0
    && (List.hd r.D.ir_issues).D.ii_offset
       < r.D.ir_file_bytes);
  check "journal report snapshot still checked"
    (r.D.ir_tables = 2 && r.D.ir_segments_checked = 4
    && r.D.ir_indexes_checked = 2);
  (* torn journal tail: phase-42, not corruption *)
  let p5 = Filename.concat dir "torn.duck" in
  write_bytes p5 (healthy ^ "\x00\x00\x00\x40abc");
  let r = report p5 in
  check "torn tail ok with dropped bytes"
    (r.D.ir_ok && r.D.ir_torn_tail_bytes = 7
    && r.D.ir_rows = 2512);
  (* truncated snapshot-only file: report, no throw *)
  let p6 = Filename.concat dir "snap.duck" in
  let db = D.open_db () in
  die (D.create_table db "solo" [ "id"; "body" ]);
  die (D.create_index db "solo" "id");
  for i = 0 to 99 do
    die
      (D.insert db "solo"
         [ D.Int (Int64.of_int i);
           D.Text (Printf.sprintf "solo-%06d-wwwwwwww" i) ])
  done;
  die (D.save db p6);
  let snap = file_bytes p6 in
  let r = report p6 in
  check "snapshot-only healthy"
    (r.D.ir_ok && r.D.ir_journal_frames = 0
    && r.D.ir_rows = 100);
  (* corrupt last index frame payload (indexes sit
     after segments; trailer is 8 bytes) *)
  let p7 = Filename.concat dir "index.duck" in
  let data = Bytes.of_string snap in
  let at = Bytes.length data - 20 in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 0xff));
  write_bytes p7 (Bytes.unsafe_to_string data);
  let r = report p7 in
  check "index issue reported"
    ((not r.D.ir_ok)
    && List.exists
         (fun i ->
           i.D.ii_kind = D.Corrupt_file
           && i.D.ii_table = Some "solo"
           && i.D.ii_segment = None)
         r.D.ir_issues);
  let p8 = Filename.concat dir "trunc.duck" in
  write_bytes p8 (String.sub snap 0 (String.length snap / 2));
  let r = report p8 in
  check "truncated snapshot reported corrupt"
    ((not r.D.ir_ok)
    && List.exists
         (fun i -> i.D.ii_kind = D.Corrupt_file)
         r.D.ir_issues);
  (* bad magic / unsupported / empty / missing *)
  let p9 = Filename.concat dir "magic.duck" in
  write_bytes p9 "NOTADUCK........";
  let r = report p9 in
  check "bad magic reported corrupt"
    ((not r.D.ir_ok) && r.D.ir_format = 0
    && (List.hd r.D.ir_issues).D.ii_kind = D.Corrupt_file);
  let p10 = Filename.concat dir "future.duck" in
  write_bytes p10 ("DUCKDB9\n" ^ String.make 64 '\x00');
  let r = report p10 in
  check "future format reported unsupported"
    ((not r.D.ir_ok)
    && (List.hd r.D.ir_issues).D.ii_kind
       = D.Unsupported_file);
  let p11 = Filename.concat dir "empty.duck" in
  write_bytes p11 "";
  let r = report p11 in
  check "empty file reported corrupt"
    ((not r.D.ir_ok)
    && (List.hd r.D.ir_issues).D.ii_kind = D.Corrupt_file);
  check "missing file is io error"
    (match
       D.integrity_check_file
         (Filename.concat dir "nope.duck")
     with
     | Error e -> e.D.kind = D.Io_error
     | Ok _ -> false);
  Printf.printf "phase159: %d/%d ok\n%!"
    (!total - !failures) !total;
  if !failures > 0 then exit 1
