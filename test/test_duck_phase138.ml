(* Phase 138: incremental compaction, third substep.
   Phase 136/137 reuse untouched tables' frames at their
   old offsets, but only while the new directory fits the
   old directory slot: inserting into a packed (indexed)
   table grows its directory chunk table by 8 bytes per
   256 payload bytes, so the ordinary OCOC shape -- append
   messages, journal-compact -- grew the directory and
   fell back to a full rebuild of every table almost
   every time.  This phase reserves directory slack (a
   sparse hole after the directory frame) on contiguous
   snapshot writes and lets a preserving rewrite grow the
   directory into that slack (or any dead head space)
   up to the first reused frame.  No format change
   (DUCKDB7): segment/index offsets already come from
   the directory, so older readers read slack files
   unchanged.  Synthetic data only; never touches a real
   opencode.db. *)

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

let contains s needle =
  let n = String.length s and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub s i m = needle || go (i + 1))
  in
  m = 0 || go 0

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

let body tag i len =
  let s = Printf.sprintf "%s-%06d-" tag i in
  s ^ String.make (max 0 (len - String.length s)) 'x'

let stats db =
  match D.last_compaction_stats db with
  | Some s ->
      Printf.printf
        "compaction stats reused_tables %d reused %d rebuilt %d \
         dead %d\n%!"
        s.D.cs_reused_tables s.D.cs_reused_bytes
        s.D.cs_rebuilt_bytes s.D.cs_dead_bytes;
      Some s
  | None -> None

(* directory frame payload length, read off the file:
   magic (8) + header frame (4+5+8), then u32be length *)
let dir_len_of path =
  let data = file_bytes path in
  let at = 8 + 4 + 5 + 8 in
  (Char.code data.[at] lsl 24)
  lor (Char.code data.[at + 1] lsl 16)
  lor (Char.code data.[at + 2] lsl 8)
  lor Char.code data.[at + 3]

(* big first, so its segment sits right after the
   directory slot: directory growth can only be absorbed
   by reserved slack, never by dead head frames *)
let build path =
  let db = D.open_db () in
  die (D.create_table db "big" [ "id"; "body" ]);
  die (D.create_table db "mid" [ "id"; "body" ]);
  die (D.create_table db "small" [ "id"; "v" ]);
  die (D.create_table db "plain" [ "id"; "body" ]);
  List.iter
    (fun t -> die (D.create_index db t "id"))
    [ "big"; "mid"; "small" ];
  for i = 0 to 7999 do
    die
      (D.insert db "big"
         [ D.Int (Int64.of_int i); D.Text (body "big" i 400) ])
  done;
  for i = 0 to 999 do
    die
      (D.insert db "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done;
  for i = 0 to 9 do
    die
      (D.insert db "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 2000) ])
  done;
  for i = 0 to 1999 do
    die
      (D.insert db "plain"
         [ D.Int (Int64.of_int i); D.Text (body "plain" i 200) ])
  done;
  die (D.save db path);
  db

let insert_mid db first count =
  for i = first to first + count - 1 do
    die
      (D.insert db "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done

let () =
  let dir = temp_dir "duck_phase138" in
  let path = Filename.concat dir "db.duck" in
  ignore (build path);
  Printf.printf "fixture snapshot %d bytes dir_len %d\n%!"
    (Unix.stat path).Unix.st_size (dir_len_of path);
  (* cold reopen; append to a packed table (directory
     chunk table grows), journal-save, compact *)
  let db = die (D.load path) in
  let dir_before = dir_len_of path in
  insert_mid db 1000 100;
  die (D.save db path);
  die (D.compact db path);
  Printf.printf "dir_len %d -> %d\n%!" dir_before
    (dir_len_of path);
  check "directory grew on packed insert"
    (dir_len_of path > dir_before);
  check "grown directory still reuses untouched tables"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_reused_bytes > 3_000_000
         && s.D.cs_rebuilt_bytes < 1_000_000
     | None -> false);
  check "big stayed lazy through grown-directory reuse"
    (not (D.table_materialized db "big"));
  let db2 = die (D.load path) in
  check "data intact after grown-directory compaction"
    (List.length (die (D.select_all db2 "big")) = 8000
     && List.length (die (D.select_all db2 "mid")) = 1100
     && List.length (die (D.select_all db2 "plain")) = 2000);
  (match die (D.lookup_by db2 "mid" "id" (D.Int 1099L)) with
   | [ [ D.Int 1099L; D.Text s ] ] ->
       check "appended row lookup" (s = body "mid" 1099 200)
   | _ -> check "appended row lookup" false);
  (* repeated growth rounds consume slack gradually and
     keep reusing *)
  insert_mid db 1100 100;
  die (D.save db path);
  die (D.compact db path);
  check "second growth round reuses again"
    (match stats db with
     | Some s -> s.D.cs_reused_tables = 3
     | None -> false);
  insert_mid db 1200 100;
  die (D.save db path);
  die (D.compact db path);
  check "third growth round reuses again"
    (match stats db with
     | Some s -> s.D.cs_reused_tables = 3
     | None -> false);
  (* materialized big + growth: phase-137 layout reuse
     under a grown directory *)
  ignore (die (D.select_all db "big"));
  insert_mid db 1300 100;
  die (D.save db path);
  die (D.compact db path);
  check "materialized reuse under grown directory"
    (match stats db with
     | Some s -> s.D.cs_reused_tables = 3
     | None -> false);
  check "big rows intact materialized"
    (List.length (die (D.select_all db "big")) = 8000);
  (* a brand-new table grows the directory by its entry;
     existing tables still reuse *)
  die (D.create_table db "extra" [ "id"; "v" ]);
  die (D.insert db "extra" [ D.Int 1L; D.Text "one" ]);
  die (D.save db path);
  die (D.compact db path);
  check "new table entry growth still reuses"
    (match stats db with
     | Some s -> s.D.cs_reused_tables = 4
     | None -> false);
  let db3 = die (D.load path) in
  check "new table survives compaction"
    (die (D.select_all db3 "extra")
     = [ [ D.Int 1L; D.Text "one" ] ]
     && List.length (die (D.select_all db3 "mid")) = 1400);
  (* growth beyond the reserved slack: honest fallback
     to a full rebuild (reused 0), data intact, and the
     fallback re-reserves slack so the next growth round
     reuses again *)
  let bpath = Filename.concat dir "beyond.duck" in
  ignore (build bpath);
  let bdb = die (D.load bpath) in
  die
    (D.set_journal_compaction bdb ~max_frames:1_000_000
       ~max_bytes:(1024 * 1024 * 1024));
  insert_mid bdb 1000 20000;
  die (D.save bdb bpath);
  die (D.compact bdb bpath);
  check "growth beyond slack falls back to full rebuild"
    (match stats bdb with
     | Some s -> s.D.cs_reused_tables = 0
     | None -> false);
  let bdb2 = die (D.load bpath) in
  check "beyond-slack data intact"
    (List.length (die (D.select_all bdb2 "mid")) = 21000
     && List.length (die (D.select_all bdb2 "big")) = 8000);
  die (D.create_table bdb "extra" [ "id"; "v" ]);
  die (D.insert bdb "extra" [ D.Int 1L; D.Text "one" ]);
  die (D.save bdb bpath);
  die (D.compact bdb bpath);
  check "fallback re-reserved slack for next growth"
    (match stats bdb with
     | Some s ->
         s.D.cs_reused_tables = 4
         && s.D.cs_reused_bytes > 3_000_000
     | None -> false);
  (* corrupt reused segment under a grown directory:
     checksum failure, file and journal untouched *)
  let cpath = Filename.concat dir "corrupt.duck" in
  ignore (build cpath);
  let cdb = die (D.load cpath) in
  insert_mid cdb 1000 100;
  die (D.save cdb cpath);
  let data = Bytes.of_string (file_bytes cpath) in
  let marker = "big-000042-" in
  let rec find i =
    if Bytes.sub_string data i (String.length marker) = marker
    then i
    else find (i + 1)
  in
  let at = find 0 in
  Bytes.set data (at + 20)
    (Char.chr (Char.code (Bytes.get data (at + 20)) lxor 1));
  write_bytes cpath (Bytes.unsafe_to_string data);
  let before = file_bytes cpath in
  (match D.compact cdb cpath with
   | Error e ->
       check "corrupt segment fails grown-directory compaction"
         (contains e "frame checksum mismatch")
   | Ok () ->
       check "corrupt segment fails grown-directory compaction"
         false);
  check "failed compaction leaves file untouched"
    (file_bytes cpath = before);
  let frames, _ = D.journal_stats cdb in
  check "failed compaction keeps journal" (frames > 0);
  check "failed compaction records no stats"
    (D.last_compaction_stats cdb = None);
  (* tiny db: no slack reserved (directory below the
     threshold), file stays contiguous-sized *)
  let tpath = Filename.concat dir "tiny.duck" in
  let tdb = D.open_db () in
  die (D.create_table tdb "t" [ "id"; "v" ]);
  die (D.create_index tdb "t" "id");
  for i = 0 to 9 do
    die
      (D.insert tdb "t"
         [ D.Int (Int64.of_int i); D.Text (body "t" i 100) ])
  done;
  die (D.save tdb tpath);
  let tsize = (Unix.stat tpath).Unix.st_size in
  Printf.printf "tiny snapshot %d bytes dir_len %d\n%!" tsize
    (dir_len_of tpath);
  check "tiny db reserves no slack" (tsize < 8192);
  let tdb2 = die (D.load tpath) in
  check "tiny db reloads"
    (List.length (die (D.select_all tdb2 "t")) = 10);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
