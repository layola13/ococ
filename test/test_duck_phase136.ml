(* Phase 136: incremental compaction, first substep.
   Journal compaction used to rewrite the whole snapshot
   by materializing every table, re-encoding every segment
   and rebuilding every index, even when the journal only
   touched one small table: a cold process that opened a
   large db, updated one row and hit the compaction
   threshold paid the full table set in RSS (the project's
   top budget) plus the encode/sort CPU.  This phase
   reuses the segment and index frames of tables untouched
   since the base snapshot verbatim (checksum-verified
   while copying, kept at their old offsets so index row
   offsets stay valid), appends only the changed tables'
   frames past the old snapshot end, and leaves the reused
   tables lazy.  No format change (DUCKDB7): the directory
   already points at arbitrary frame offsets, gaps left by
   superseded frames are dead bytes inside the snapshot,
   and a dead-byte threshold (or a growing directory)
   falls back to the old contiguous full rewrite, which
   reclaims them.  Synthetic data only; never touches a
   real opencode.db. *)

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

let () =
  let dir = temp_dir "duck_phase136" in
  let path = Filename.concat dir "db.duck" in
  (* small first: growing it would shift every later
     table under the old contiguous layout *)
  let db = D.open_db () in
  die (D.create_table db "small" [ "id"; "v" ]);
  die (D.create_table db "big" [ "id"; "body" ]);
  die (D.create_table db "mid" [ "id"; "body" ]);
  die (D.create_table db "churn" [ "id"; "body" ]);
  List.iter
    (fun t -> die (D.create_index db t "id"))
    [ "small"; "big"; "mid"; "churn" ];
  for i = 0 to 9 do
    die
      (D.insert db "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 2000) ])
  done;
  for i = 0 to 11999 do
    die
      (D.insert db "big"
         [ D.Int (Int64.of_int i); D.Text (body "big" i 400) ])
  done;
  for i = 0 to 2999 do
    die
      (D.insert db "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done;
  for i = 0 to 199 do
    die
      (D.insert db "churn"
         [ D.Int (Int64.of_int i); D.Text (body "churn" i 3000) ])
  done;
  die (D.save db path);
  check "fresh snapshot reuses nothing"
    (match D.last_compaction_stats db with
     | Some s -> s.D.cs_reused_tables = 0 && s.D.cs_dead_bytes = 0
     | None -> false);
  let size0 = (Unix.stat path).Unix.st_size in
  Printf.printf "fixture snapshot %d bytes\n%!" size0;
  (* cold reopen: every table lazy; one small update,
     journal append, then compaction *)
  let db = die (D.load path) in
  check "cold load leaves big lazy"
    (not (D.table_materialized db "big"));
  ignore (die
    (D.update_by_key db "small" "id" (D.Int 3L) (fun _ ->
         [ D.Int 3L; D.Text (body "smallnew" 3 3000) ])));
  die (D.save db path);
  let frames, _ = D.journal_stats db in
  check "small update journaled" (frames > 0);
  Gc.full_major ();
  let heap_before = (Gc.stat ()).Gc.heap_words in
  die (D.compact db path);
  Gc.full_major ();
  let heap_after = (Gc.stat ()).Gc.heap_words in
  Printf.printf "heap words before compact %d after %d\n%!"
    heap_before heap_after;
  check "compaction leaves untouched big lazy"
    (not (D.table_materialized db "big"));
  check "compaction leaves untouched mid lazy"
    (not (D.table_materialized db "mid"));
  check "compaction leaves untouched churn lazy"
    (not (D.table_materialized db "churn"));
  check "compaction heap growth bounded"
    (heap_after - heap_before < 400_000);
  (match D.last_compaction_stats db with
   | Some s ->
       Printf.printf
         "compaction stats reused_tables %d reused %d rebuilt %d \
          dead %d\n%!"
         s.D.cs_reused_tables s.D.cs_reused_bytes
         s.D.cs_rebuilt_bytes s.D.cs_dead_bytes;
       check "compaction stats reuse split"
         (s.D.cs_reused_tables = 3
          && s.D.cs_reused_bytes > 5_000_000
          && s.D.cs_rebuilt_bytes < 300_000
          && s.D.cs_dead_bytes > 0
          && s.D.cs_dead_bytes < 200_000)
   | None -> check "compaction stats reuse split" false);
  let frames, bytes = D.journal_stats db in
  check "journal cleared by compaction" (frames = 0 && bytes = 0);
  (match die (D.lookup_by db "big" "id" (D.Int 11999L)) with
   | [ [ D.Int 11999L; D.Text s ] ] ->
       check "big lookup after compaction"
         (s = body "big" 11999 400)
   | _ -> check "big lookup after compaction" false);
  (match die (D.lookup_by db "small" "id" (D.Int 3L)) with
   | [ [ D.Int 3L; D.Text s ] ] ->
       check "small update survives compaction"
         (s = body "smallnew" 3 3000)
   | _ -> check "small update survives compaction" false);
  (* reload from the compacted file: full data check *)
  let db2 = die (D.load path) in
  let big_rows = die (D.select_all db2 "big") in
  check "reloaded big row count" (List.length big_rows = 12000);
  check "reloaded big last row"
    (List.nth big_rows 11999
     = [ D.Int 11999L; D.Text (body "big" 11999 400) ]);
  check "reloaded mid row count"
    (List.length (die (D.select_all db2 "mid")) = 3000);
  (* second reuse compaction on the same db value *)
  ignore (die
    (D.update_by_key db "small" "id" (D.Int 4L) (fun _ ->
         [ D.Int 4L; D.Text (body "smallnew" 4 3000) ])));
  die (D.save db path);
  die (D.compact db path);
  check "second compaction still leaves big lazy"
    (not (D.table_materialized db "big"));
  (* dead-gap reclaim: churn is rebuilt each compaction,
     its superseded frames accumulate as dead bytes until
     the threshold forces the contiguous full rewrite *)
  let churn_round tag =
    ignore (die
      (D.update_by_key db "churn" "id" (D.Int 7L) (fun _ ->
           [ D.Int 7L; D.Text (body tag 7 3000) ])));
    die (D.save db path);
    die (D.compact db path);
    (Unix.stat path).Unix.st_size
  in
  let size1 = churn_round "churn-a" in
  check "churn compaction 1 reuses big"
    (not (D.table_materialized db "big"));
  let size2 = churn_round "churn-b" in
  check "churn compaction 2 reuses big"
    (not (D.table_materialized db "big"));
  let size3 = churn_round "churn-c" in
  Printf.printf "churn sizes %d %d %d\n%!" size1 size2 size3;
  check "dead-gap threshold reclaims (file shrinks)"
    (size3 < size2);
  check "reclaim rewrite materializes big (full path)"
    (D.table_materialized db "big");
  check "reclaim stats reuse nothing"
    (match D.last_compaction_stats db with
     | Some s -> s.D.cs_reused_tables = 0 && s.D.cs_dead_bytes = 0
     | None -> false);
  let db3 = die (D.load path) in
  check "data intact after reclaim"
    (List.length (die (D.select_all db3 "big")) = 12000
     && List.length (die (D.select_all db3 "churn")) = 200);
  (* corrupt untouched segment: compaction must still
     fail with the historical message and leave the file
     and journal untouched *)
  let cpath = Filename.concat dir "corrupt.duck" in
  write_bytes cpath (file_bytes path);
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
  let cdb = die (D.load cpath) in
  ignore (die
    (D.update_by_key cdb "small" "id" (D.Int 5L) (fun _ ->
         [ D.Int 5L; D.Text (body "smallnew" 5 3000) ])));
  die (D.save cdb cpath);
  let before = file_bytes cpath in
  (match D.compact cdb cpath with
   | Error e ->
       check "corrupt reused segment fails compaction"
         (contains e "frame checksum mismatch")
   | Ok () -> check "corrupt reused segment fails compaction" false);
  check "failed compaction leaves file untouched"
    (file_bytes cpath = before);
  let frames, _ = D.journal_stats cdb in
  check "failed compaction keeps journal" (frames > 0);
  check "failed compaction records no stats"
    (D.last_compaction_stats cdb = None);
  (* directory growth (new table + new index) falls back
     to the contiguous rewrite and stays correct *)
  let gdb = die (D.load path) in
  die (D.create_table gdb "extra" [ "id"; "v" ]);
  die (D.create_index gdb "extra" "id");
  die (D.insert gdb "extra" [ D.Int 1L; D.Text "one" ]);
  die (D.save gdb path);
  die (D.compact gdb path);
  let gdb2 = die (D.load path) in
  check "directory-growth compaction correct"
    (die (D.select_all gdb2 "extra")
     = [ [ D.Int 1L; D.Text "one" ] ]
     && List.length (die (D.select_all gdb2 "big")) = 12000);
  (* torn journal tail: compaction drops it as before *)
  let tpath = Filename.concat dir "torn.duck" in
  write_bytes tpath (file_bytes path);
  let oc =
    Unix.openfile tpath [ Unix.O_WRONLY; Unix.O_APPEND ] 0o600
  in
  ignore (Unix.write oc (Bytes.of_string "\000\000") 0 2);
  Unix.close oc;
  let tdb = die (D.load tpath) in
  die (D.compact tdb tpath);
  let tdb2 = die (D.load tpath) in
  check "torn tail compaction correct"
    (List.length (die (D.select_all tdb2 "big")) = 12000);
  (* replaced base file: compaction refuses via the
     materialize inode guard, as before *)
  let rpath = Filename.concat dir "replaced.duck" in
  write_bytes rpath (file_bytes path);
  let rdb = die (D.load rpath) in
  let other = Filename.concat dir "other.duck" in
  let odb = D.open_db () in
  die (D.create_table odb "x" [ "id" ]);
  die (D.insert odb "x" [ D.Int 1L ]);
  die (D.save odb other);
  Unix.rename other rpath;
  (match D.compact rdb rpath with
   | Error e ->
       check "replaced base compaction refused"
         (contains e "base file replaced under us")
   | Ok () -> check "replaced base compaction refused" false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
