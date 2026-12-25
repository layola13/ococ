(* Phase 160: Duck_db.recover_file -- the sqlite3
   .recover analogue for .duck files.  Before this
   phase a corrupt segment made its table unreadable
   and a corrupt journal frame failed the whole load
   (phase 159 could locate the damage but not salvage
   past it): there was no entry point that skipped
   bad segments / bad journal frames and wrote the
   surviving rows to a new file.  Recover is read-only
   on the source, never clobbers the destination,
   salvages every good segment and every journal frame
   that still applies (a frame applies atomically or
   is dropped whole), and reports what was dropped
   (table / segment / frame offset / known row count).
   A healthy file recovers as an equivalent copy; a
   torn journal tail keeps phase-42 semantics.  Bad
   magic / future format / unreadable header or
   directory is an honest classified error and writes
   nothing.  No format change (DUCKDB7).  Synthetic
   data only. *)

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

let contains hay needle =
  let n = String.length needle in
  let rec go i =
    i + n <= String.length hay
    && (String.sub hay i n = needle || go (i + 1))
  in
  go 0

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

let recover src dst =
  match D.recover_file src dst with
  | Ok r -> r
  | Error e -> failwith e.D.message

let integrity_ok path =
  match D.integrity_check_file path with
  | Ok r -> r.D.ir_ok && D.integrity_report_to_lines r = [ "ok" ]
  | Error _ -> false

let ids db table =
  match D.select_all db table with
  | Ok rows ->
      List.filter_map
        (function D.Int i :: _ -> Some (Int64.to_int i) | _ -> None)
        rows
  | Error e -> failwith e

let () =
  let dir = temp_dir "duck_phase160" in
  let path = Filename.concat dir "db.duck" in
  build path;
  let healthy = file_bytes path in
  (* healthy file: equivalent copy, nothing dropped,
     source untouched, product integrity-ok and loads *)
  let dst = Filename.concat dir "healthy-recovered.duck" in
  let r = recover path dst in
  check "healthy recover nothing dropped"
    (r.D.rr_dropped = [] && r.D.rr_rows_dropped = 0
    && r.D.rr_segments_dropped = 0
    && r.D.rr_journal_frames_dropped = 0
    && r.D.rr_torn_tail_bytes = 0);
  check "healthy recover counts"
    (r.D.rr_format = 7 && r.D.rr_tables = 2
    && r.D.rr_rows_recovered = 2512
    && r.D.rr_segments_recovered = 4
    && r.D.rr_journal_frames_recovered >= 1
    && r.D.rr_source_bytes = String.length healthy);
  check "healthy recover equivalent copy"
    (file_bytes dst = healthy);
  check "healthy recovered integrity ok" (integrity_ok dst);
  let db = die (D.load dst) in
  check "healthy recovered loads all rows"
    (List.length (ids db "alpha") = 2501
    && List.length (ids db "beta") = 11);
  check "healthy lines are ok"
    (D.recover_report_to_lines r = [ "ok" ]);
  check "healthy source untouched" (file_bytes path = healthy);
  (* destination exists: honest error, no clobber *)
  let dst2 = Filename.concat dir "exists.duck" in
  write_bytes dst2 "sentinel";
  check "existing destination refused"
    (match D.recover_file path dst2 with
     | Error _ -> file_bytes dst2 = "sentinel"
     | Ok _ -> false);
  check "source as destination refused"
    (match D.recover_file path path with
     | Error _ -> file_bytes path = healthy
     | Ok _ -> false);
  (* corrupt one alpha segment: its 1024 rows drop,
     the other alpha segments, beta and the journal
     rows salvage; product integrity-ok *)
  let p2 = Filename.concat dir "seg.duck" in
  copy path p2;
  let at = flip_in p2 "alpha-000123-xxxxxxxx" in
  let before = file_bytes p2 in
  let dst3 = Filename.concat dir "seg-recovered.duck" in
  let r = recover p2 dst3 in
  check "segment recover counts"
    (r.D.rr_segments_recovered = 3
    && r.D.rr_segments_dropped = 1
    && r.D.rr_rows_dropped = 1024
    && r.D.rr_rows_recovered = 1488
    && r.D.rr_journal_frames_dropped = 0);
  (match r.D.rr_dropped with
   | [ d ] ->
       check "segment dropped located"
         (d.D.rd_kind = D.Corrupt_file
         && d.D.rd_table = Some "alpha"
         && d.D.rd_segment = Some 0
         && d.D.rd_rows_dropped = 1024
         && d.D.rd_offset <= at)
   | _ -> check "segment dropped located" false);
  check "segment recovered integrity ok" (integrity_ok dst3);
  let db = die (D.load dst3) in
  let alpha_ids = ids db "alpha" in
  check "segment salvaged rows"
    (List.length alpha_ids = 1477
    && List.hd alpha_ids = 1024
    && List.mem 9999 alpha_ids
    && not (List.mem 123 alpha_ids)
    && List.length (ids db "beta") = 11);
  check "segment lines name the table"
    (match D.recover_report_to_lines r with
     | [ line ] -> contains line "alpha"
     | _ -> false);
  check "segment source untouched" (file_bytes p2 = before);
  (* corrupt middle journal frame of three: load fails
     whole, recover salvages snapshot + frames 1 and 3 *)
  let p3 = Filename.concat dir "journal.duck" in
  let db = D.open_db () in
  die (D.create_table db "t" [ "id"; "body" ]);
  die (D.create_index db "t" "id");
  for i = 0 to 9 do
    die
      (D.insert db "t"
         [ D.Int (Int64.of_int i);
           D.Text (Printf.sprintf "snap-%06d-wwwwwwww" i) ])
  done;
  die (D.save db p3);
  List.iter
    (fun i ->
      let db = die (D.load p3) in
      die
        (D.insert db "t"
           [ D.Int (Int64.of_int i);
             D.Text (Printf.sprintf "journal-frame-%d-zzzz" i) ]);
      die (D.save db p3))
    [ 100; 101; 102 ];
  ignore (flip_in p3 "journal-frame-101-zzzz");
  let before = file_bytes p3 in
  check "corrupt journal load fails whole"
    (match D.load p3 with Ok _ -> false | Error _ -> true);
  let dst4 = Filename.concat dir "journal-recovered.duck" in
  let r = recover p3 dst4 in
  check "journal recover counts"
    (r.D.rr_rows_recovered = 12
    && r.D.rr_journal_frames_recovered = 2
    && r.D.rr_journal_frames_dropped = 1
    && r.D.rr_segments_dropped = 0);
  (match r.D.rr_dropped with
   | [ d ] ->
       check "journal dropped located"
         (d.D.rd_kind = D.Corrupt_file
         && d.D.rd_table = None && d.D.rd_segment = None
         && d.D.rd_offset > 0
         && d.D.rd_offset < r.D.rr_source_bytes)
   | _ -> check "journal dropped located" false);
  check "journal recovered integrity ok" (integrity_ok dst4);
  let db = die (D.load dst4) in
  let t_ids = ids db "t" in
  check "journal salvaged frames around the bad one"
    (List.mem 100 t_ids && List.mem 102 t_ids
    && not (List.mem 101 t_ids)
    && List.length t_ids = 12);
  check "journal source untouched" (file_bytes p3 = before);
  (* journal frame whose delete targets a dropped
     segment row: the whole frame drops atomically,
     its beta insert does not half-apply *)
  let p4 = Filename.concat dir "atomic.duck" in
  build p4;
  let db = die (D.load p4) in
  ignore
    (die
       (D.delete_where db "alpha" (function
         | D.Int 5L :: _ -> true
         | _ -> false)));
  die
    (D.insert db "beta"
       [ D.Int 777L; D.Text "atomic-beta-row-zzzz" ]);
  die (D.save db p4);
  ignore (flip_in p4 "alpha-000123-xxxxxxxx");
  let dst5 = Filename.concat dir "atomic-recovered.duck" in
  let r = recover p4 dst5 in
  check "atomic frame dropped whole"
    (r.D.rr_segments_dropped = 1
    && r.D.rr_journal_frames_dropped = 1
    && r.D.rr_rows_recovered = 1488);
  let db = die (D.load dst5) in
  check "atomic beta insert rolled back"
    (not (List.mem 777 (ids db "beta"))
    && List.length (ids db "alpha") = 1477
    && List.length (ids db "beta") = 11);
  check "atomic recovered integrity ok" (integrity_ok dst5);
  (* torn journal tail: phase-42, recover the clean
     prefix, report the dropped bytes *)
  let p5 = Filename.concat dir "torn.duck" in
  write_bytes p5 (healthy ^ "\x00\x00\x00\x40abc");
  let dst6 = Filename.concat dir "torn-recovered.duck" in
  let r = recover p5 dst6 in
  check "torn tail recovered clean prefix"
    (r.D.rr_torn_tail_bytes = 7 && r.D.rr_dropped = []
    && r.D.rr_rows_recovered = 2512
    && file_bytes dst6 = healthy
    && integrity_ok dst6);
  (* garbage tail with implausible length: cannot
     resync, dropped as one tail range, rows salvage *)
  let p6 = Filename.concat dir "garbage.duck" in
  write_bytes p6 (healthy ^ "\xff\xff\xff\xffgarbage-tail");
  let dst7 = Filename.concat dir "garbage-recovered.duck" in
  let r = recover p6 dst7 in
  check "garbage tail dropped, rows salvaged"
    (r.D.rr_journal_frames_dropped = 1
    && r.D.rr_rows_recovered = 2512
    && integrity_ok dst7);
  (* corrupt index frame: rows salvage, index rebuilt *)
  let p7 = Filename.concat dir "solo.duck" in
  let db = D.open_db () in
  die (D.create_table db "solo" [ "id"; "body" ]);
  die (D.create_index db "solo" "id");
  for i = 0 to 99 do
    die
      (D.insert db "solo"
         [ D.Int (Int64.of_int i);
           D.Text (Printf.sprintf "solo-%06d-wwwwwwww" i) ])
  done;
  die (D.save db p7);
  let snap = file_bytes p7 in
  let p8 = Filename.concat dir "index.duck" in
  let data = Bytes.of_string snap in
  let at = Bytes.length data - 20 in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 0xff));
  write_bytes p8 (Bytes.unsafe_to_string data);
  let dst8 = Filename.concat dir "index-recovered.duck" in
  let r = recover p8 dst8 in
  check "index dropped and rebuilt, rows salvaged"
    (r.D.rr_indexes_dropped = 1
    && r.D.rr_rows_recovered = 100
    && r.D.rr_rows_dropped = 0
    && integrity_ok dst8
    && List.length (ids (die (D.load dst8)) "solo") = 100);
  (* truncated snapshot: segment and index beyond EOF
     drop, empty table salvages integrity-ok *)
  let p9 = Filename.concat dir "trunc.duck" in
  write_bytes p9 (String.sub snap 0 (String.length snap / 2));
  let dst9 = Filename.concat dir "trunc-recovered.duck" in
  let r = recover p9 dst9 in
  check "truncated snapshot salvages empty table"
    (r.D.rr_segments_dropped = 1
    && r.D.rr_indexes_dropped = 1
    && r.D.rr_rows_dropped = 100
    && r.D.rr_rows_recovered = 0
    && integrity_ok dst9
    && ids (die (D.load dst9)) "solo" = []);
  (* bad magic / future / empty / missing: classified
     error, destination not created *)
  let expect_error name bytes kind =
    let src = Filename.concat dir (name ^ ".duck") in
    (match bytes with
     | Some b -> write_bytes src b
     | None -> ());
    let dst = Filename.concat dir (name ^ "-recovered.duck") in
    check name
      (match D.recover_file src dst with
       | Error e ->
           e.D.kind = kind && not (Sys.file_exists dst)
       | Ok _ -> false)
  in
  expect_error "bad-magic" (Some "NOTADUCK........")
    D.Corrupt_file;
  expect_error "future" (Some ("DUCKDB9\n" ^ String.make 64 '\x00'))
    D.Unsupported_file;
  expect_error "empty" (Some "") D.Corrupt_file;
  expect_error "missing" None D.Io_error;
  (* keyed-batch journal frame targeting a salvaged
     segment row applies; table created in the journal
     salvages with its rows *)
  let p10 = Filename.concat dir "keyed.duck" in
  build p10;
  let db = die (D.load p10) in
  ignore
    (die
       (D.update_by_key db "alpha" "id" (D.Int 2000L)
          (function
            | [ id; _ ] -> [ id; D.Text "keyed-updated-body" ]
            | row -> row)));
  die (D.create_table db "gamma" [ "id"; "body" ]);
  die
    (D.insert db "gamma"
       [ D.Int 1L; D.Text "gamma-journal-row" ]);
  die (D.save db p10);
  ignore (flip_in p10 "alpha-000123-xxxxxxxx");
  let dst10 = Filename.concat dir "keyed-recovered.duck" in
  let r = recover p10 dst10 in
  let db = die (D.load dst10) in
  check "keyed frame and journal table salvaged"
    (r.D.rr_tables = 3
    && r.D.rr_journal_frames_dropped = 0
    && ids db "gamma" = [ 1 ]
    && (match D.select_all db "alpha" with
        | Ok rows ->
            List.exists
              (function
                | [ D.Int 2000L; D.Text "keyed-updated-body" ] ->
                    true
                | _ -> false)
              rows
        | Error _ -> false)
    && integrity_ok dst10);
  (* corrupt header frame: nothing locatable, honest
     error, destination not created *)
  let p11 = Filename.concat dir "header.duck" in
  copy path p11;
  let data = Bytes.of_string (file_bytes p11) in
  Bytes.set data 14
    (Char.chr (Char.code (Bytes.get data 14) lxor 0xff));
  write_bytes p11 (Bytes.unsafe_to_string data);
  let dst11 = Filename.concat dir "header-recovered.duck" in
  check "corrupt header is error, no destination"
    (match D.recover_file p11 dst11 with
     | Error e ->
         e.D.kind = D.Corrupt_file
         && not (Sys.file_exists dst11)
     | Ok _ -> false);
  (* destination in a missing directory: io error,
     source untouched *)
  check "unwritable destination is io error"
    (match
       D.recover_file path
         (Filename.concat dir "no-such-dir/out.duck")
     with
     | Error e ->
         e.D.kind = D.Io_error && file_bytes path = healthy
     | Ok _ -> false);
  Printf.printf "phase160: %d/%d ok\n%!"
    (!total - !failures) !total;
  if !failures > 0 then exit 1
