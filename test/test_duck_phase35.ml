(* Phase 35: incremental-compile use.
   (1) overlay-merged lookup (no full hash cache after a
   cold update), (2) journal auto-compaction thresholds,
   (3) hash-compare change detection (sync_rows /
   upsert_changed_rows write only changed rows),
   (4) 16 MiB cell bound (large section in one cell).
   (5) defgraph large incremental roundtrip is measured
   in ~/workspace/defgraph-bench (REPORT.md phase35).
   Synthetic data only, isolated temp dirs. *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let is_error = function Error _ -> true | Ok _ -> false
let die = function Ok x -> x | Error e -> failwith e
let int_cell i = Duck_db.Int (Int64.of_int i)

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let file_size path = (Unix.stat path).Unix.st_size

let ids_of rows =
  List.map
    (function Duck_db.Int i :: _ -> Int64.to_int i | _ -> -1)
    rows

let () =
  let dir = temp_dir "duck35" in
  (* ---- (1) overlay-merged lookup ---- *)
  let path = Filename.concat dir "overlay.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "t" [ "id"; "name"; "data" ]);
  die (Duck_db.create_index db "t" "id");
  die (Duck_db.create_index db "t" "name");
  for i = 0 to 2999 do
    die
      (Duck_db.insert db "t"
         [ int_cell i;
           Text ("name" ^ string_of_int i);
           Text ("data" ^ string_of_int i) ])
  done;
  die (Duck_db.save db path);
  let db = die (Duck_db.load path) in
  (* cold update: re-key id 10, delete id 11, change id 12,
     cold-insert id 9999 -- all into the overlay *)
  ignore
    (die
       (Duck_db.update_by_key db "t" "id" (int_cell 10) (fun _ ->
         [ int_cell 10; Text "renamed"; Text "data10-new" ])));
  ignore (die (Duck_db.delete_by_key db "t" "id" (int_cell 11)));
  ignore
    (die
       (Duck_db.update_by_key db "t" "id" (int_cell 12) (fun _ ->
         [ int_cell 12; Text "name12"; Text "data12-new" ])));
  die
    (Duck_db.insert db "t"
       [ int_cell 9999; Text "fresh"; Text "data9999" ]);
  check "overlay nonempty after cold updates"
    (Duck_db.table_overlay_count db "t" = 4);
  check "lookup re-keyed row by id"
    (match die (Duck_db.lookup_by db "t" "id" (int_cell 10)) with
     | [ [ _; Text "renamed"; Text "data10-new" ] ] -> true
     | _ -> false);
  check "lookup re-keyed row by new name"
    (ids_of (die (Duck_db.lookup_by db "t" "name" (Text "renamed")))
     = [ 10 ]);
  check "lookup by old name is empty"
    (die (Duck_db.lookup_by db "t" "name" (Text "name10")) = []);
  check "lookup deleted row is empty"
    (die (Duck_db.lookup_by db "t" "id" (int_cell 11)) = []);
  check "lookup changed row"
    (match die (Duck_db.lookup_by db "t" "id" (int_cell 12)) with
     | [ [ _; _; Text "data12-new" ] ] -> true
     | _ -> false);
  check "lookup cold-inserted row"
    (ids_of (die (Duck_db.lookup_by db "t" "name" (Text "fresh")))
     = [ 9999 ]);
  check "lookup untouched row through overlay"
    (match die (Duck_db.lookup_by db "t" "id" (int_cell 13)) with
     | [ [ _; Text "name13"; Text "data13" ] ] -> true
     | _ -> false);
  check "batch lookup merges overlay"
    (List.map ids_of
       (die
          (Duck_db.lookup_many_by db "t" "id"
             [ int_cell 10; int_cell 11; int_cell 9999; int_cell 13 ]))
     = [ [ 10 ]; []; [ 9999 ]; [ 13 ] ]);
  check "batch meta merges overlay"
    (match
       die
         (Duck_db.lookup_many_meta_by db "t" "name"
            [ Text "renamed"; Text "name10" ])
     with
     | [ [ m ]; [] ] -> (
         match m.Duck_db.meta_cells with
         | [ Duck_db.Meta_int 10L; _; Duck_db.Meta_text_len 10 ] -> true
         | _ -> false)
     | _ -> false);
  check "no hash cache built (id index)"
    (not (Duck_db.index_cache_built db "t" "id"));
  check "no hash cache built (name index)"
    (not (Duck_db.index_cache_built db "t" "name"));
  check "table still lazy after overlay lookups"
    (not (Duck_db.table_materialized db "t"));
  (* journal replay rebuilds the same overlay *)
  die (Duck_db.save db path);
  let db = die (Duck_db.load path) in
  check "overlay survives journal replay"
    (Duck_db.table_overlay_count db "t" = 4
     && ids_of (die (Duck_db.lookup_by db "t" "name" (Text "renamed")))
        = [ 10 ]
     && die (Duck_db.lookup_by db "t" "id" (int_cell 11)) = []);
  check "no hash cache after replay lookup"
    (not (Duck_db.index_cache_built db "t" "id"));
  (* duplicate-key order with a changed-in replacement *)
  let dpath = Filename.concat dir "dup.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "d" [ "id"; "k"; "v" ]);
  die (Duck_db.create_index db "d" "id");
  die (Duck_db.create_index db "d" "k");
  List.iter
    (fun (i, k) ->
      die (Duck_db.insert db "d" [ int_cell i; Text k; Text "v" ]))
    [ (1, "a"); (2, "b"); (3, "a"); (4, "c") ];
  die (Duck_db.save db dpath);
  let db = die (Duck_db.load dpath) in
  ignore
    (die
       (Duck_db.update_by_key db "d" "id" (int_cell 2) (fun _ ->
         [ int_cell 2; Text "a"; Text "v2" ])));
  check "changed-in duplicate merges in offset order"
    (ids_of (die (Duck_db.lookup_by db "d" "k" (Text "a")))
     = [ 1; 2; 3 ]);
  ignore (die (Duck_db.delete_by_key db "d" "id" (int_cell 3)));
  die (Duck_db.insert db "d" [ int_cell 5; Text "a"; Text "v5" ]);
  check "duplicate order after delete + cold insert"
    (ids_of (die (Duck_db.lookup_by db "d" "k" (Text "a")))
     = [ 1; 2; 5 ]);
  check "duplicate lookup built no hash cache"
    (not (Duck_db.index_cache_built db "d" "k"));
  (* corruption in an untouched row: overlay lookup still
     answers, touching the corrupt row errors *)
  let cpath = Filename.concat dir "corrupt.duck" in
  let bytes = read_file path in
  let marker = "data2999" in
  let pos =
    let rec find i =
      if String.sub bytes i (String.length marker) = marker then i
      else find (i + 1)
    in
    find 0
  in
  let b = Bytes.of_string bytes in
  Bytes.set b pos 'X';
  write_file cpath (Bytes.unsafe_to_string b);
  let db = die (Duck_db.load cpath) in
  check "overlay lookup answers despite corrupt untouched row"
    (ids_of (die (Duck_db.lookup_by db "t" "name" (Text "renamed")))
     = [ 10 ]);
  check "touching corrupt row errors, no fabricated row"
    (is_error (Duck_db.lookup_by db "t" "id" (int_cell 2999)));
  (* ---- (2) journal auto-compaction ---- *)
  let jpath = Filename.concat dir "journal.duck" in
  let db = Duck_db.open_db () in
  check "default compaction thresholds"
    (Duck_db.journal_compaction_thresholds db = (1024, 8 * 1024 * 1024));
  check "non-positive threshold rejected"
    (is_error
       (Duck_db.set_journal_compaction db ~max_frames:0 ~max_bytes:10));
  die (Duck_db.create_table db "j" [ "id"; "v" ]);
  die (Duck_db.create_index db "j" "id");
  die (Duck_db.insert db "j" [ int_cell 0; Text "v0" ]);
  die (Duck_db.save db jpath);
  check "journal stats zero after snapshot"
    (Duck_db.journal_stats db = (0, 0));
  die
    (Duck_db.set_journal_compaction db ~max_frames:4
       ~max_bytes:1_000_000_000);
  let size0 = file_size jpath in
  for i = 1 to 3 do
    die
      (Duck_db.insert db "j"
         [ int_cell i; Text ("v" ^ string_of_int i) ]);
    die (Duck_db.save db jpath)
  done;
  check "three appends stay journal"
    (fst (Duck_db.journal_stats db) = 3 && file_size jpath > size0);
  die (Duck_db.insert db "j" [ int_cell 4; Text "v4" ]);
  die (Duck_db.save db jpath);
  (* phase 77: crossing the soft frame threshold inside
     an op-carrying save defers compaction; the next
     idle save performs the snapshot rewrite *)
  let deferred = Duck_db.compaction_pending db in
  die (Duck_db.save db jpath);
  check "frame threshold defers, idle save rewrites snapshot"
    (deferred && Duck_db.journal_stats db = (0, 0));
  let db = die (Duck_db.load jpath) in
  check "compacted file reloads all rows"
    (Duck_db.table_row_count db "j" = 5
     && ids_of (die (Duck_db.lookup_by db "j" "id" (int_cell 4)))
        = [ 4 ]);
  (* byte threshold *)
  die
    (Duck_db.set_journal_compaction db ~max_frames:1_000_000
       ~max_bytes:200);
  die
    (Duck_db.insert db "j" [ int_cell 5; Text (String.make 500 'x') ]);
  die (Duck_db.save db jpath);
  (* phase 77: byte threshold likewise defers out of the
     op-carrying save; idle save rewrites *)
  let deferred = Duck_db.compaction_pending db in
  die (Duck_db.save db jpath);
  check "byte threshold defers, idle save rewrites snapshot"
    (deferred && Duck_db.journal_stats db = (0, 0));
  (* loaded over-threshold journal compacts on a no-op save *)
  die
    (Duck_db.set_journal_compaction db ~max_frames:1_000_000
       ~max_bytes:1_000_000_000);
  die (Duck_db.insert db "j" [ int_cell 6; Text "v6" ]);
  die (Duck_db.save db jpath);
  die (Duck_db.insert db "j" [ int_cell 7; Text "v7" ]);
  die (Duck_db.save db jpath);
  let db = die (Duck_db.load jpath) in
  check "loaded journal frames counted"
    (fst (Duck_db.journal_stats db) = 2);
  die
    (Duck_db.set_journal_compaction db ~max_frames:2
       ~max_bytes:1_000_000_000);
  die (Duck_db.save db jpath);
  check "no-op save compacts over-threshold journal"
    (Duck_db.journal_stats db = (0, 0)
     && Duck_db.table_row_count (die (Duck_db.load jpath)) "j" = 8);
  (* ---- (3) change detection ---- *)
  let spath = Filename.concat dir "sync.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "s" [ "id"; "hash"; "data" ]);
  die (Duck_db.create_index db "s" "id");
  let row i suffix =
    [ int_cell i;
      Text ("h" ^ string_of_int i ^ suffix);
      Text ("data" ^ string_of_int i ^ suffix) ]
  in
  for i = 0 to 1999 do die (Duck_db.insert db "s" (row i "")) done;
  die (Duck_db.save db spath);
  let db = die (Duck_db.load spath) in
  let candidates =
    List.init 2000 (fun i -> i)
    |> List.filter (fun i -> i <> 7)
    |> List.map (fun i ->
           if i = 10 || i = 1000 || i = 1999 then row i "-new"
           else row i "")
    |> fun rows -> rows @ [ row 5000 ""; row 5001 "" ]
  in
  let cs = die (Duck_db.sync_rows db "s" "id" candidates) in
  check "sync changeset added"
    (cs.Duck_db.added_keys = [ int_cell 5000; int_cell 5001 ]);
  check "sync changeset modified"
    (cs.Duck_db.modified_keys
     = [ int_cell 10; int_cell 1000; int_cell 1999 ]);
  check "sync changeset deleted"
    (cs.Duck_db.deleted_keys = [ int_cell 7 ]);
  check "sync changeset unchanged count" (cs.Duck_db.unchanged_count = 1996);
  check "sync wrote only changed rows (4 journal frames)"
    (fst (Duck_db.journal_stats db) = 4);
  check "sync kept table lazy, no hash cache"
    (not (Duck_db.table_materialized db "s")
     && not (Duck_db.index_cache_built db "s" "id"));
  check "sync applied modified/added/deleted"
    (match die (Duck_db.lookup_by db "s" "id" (int_cell 10)) with
     | [ [ _; Text "h10-new"; _ ] ] ->
         die (Duck_db.lookup_by db "s" "id" (int_cell 7)) = []
         && ids_of (die (Duck_db.lookup_by db "s" "id" (int_cell 5001)))
            = [ 5001 ]
     | _ -> false);
  die (Duck_db.save db spath);
  let db = die (Duck_db.load spath) in
  let frames_before = fst (Duck_db.journal_stats db) in
  let cs = die (Duck_db.sync_rows db "s" "id" candidates) in
  check "re-sync is all unchanged, writes nothing"
    (cs.Duck_db.added_keys = [] && cs.Duck_db.modified_keys = []
     && cs.Duck_db.deleted_keys = []
     && cs.Duck_db.unchanged_count = 2001
     && fst (Duck_db.journal_stats db) = frames_before);
  let cs =
    die
      (Duck_db.upsert_changed_rows db "s" "id"
         [ row 10 "-newer"; row 6000 ""; row 11 "" ])
  in
  check "upsert subset changeset, no deletes"
    (cs.Duck_db.added_keys = [ int_cell 6000 ]
     && cs.Duck_db.modified_keys = [ int_cell 10 ]
     && cs.Duck_db.deleted_keys = []
     && cs.Duck_db.unchanged_count = 1
     && Duck_db.table_row_count db "s" = 2002);
  check "duplicate candidate key errors, writes nothing"
    (is_error
       (Duck_db.sync_rows db "s" "id" [ row 1 ""; row 1 "-x" ])
     && match die (Duck_db.lookup_by db "s" "id" (int_cell 1)) with
        | [ [ _; Text "h1"; _ ] ] -> true
        | _ -> false);
  check "sync without declared index errors"
    (is_error (Duck_db.sync_rows db "s" "hash" candidates));
  (* duplicate existing keys *)
  let db2 = Duck_db.open_db () in
  die (Duck_db.create_table db2 "dup" [ "id"; "v" ]);
  die (Duck_db.create_index db2 "dup" "id");
  die (Duck_db.insert db2 "dup" [ int_cell 1; Text "a" ]);
  die (Duck_db.insert db2 "dup" [ int_cell 1; Text "b" ]);
  check "sync duplicate existing key errors"
    (is_error
       (Duck_db.sync_rows db2 "dup" "id" [ [ int_cell 1; Text "a" ] ]));
  (* row_hash matches the index checksum notion: equal rows
     hash equal, changed rows differ *)
  check "row_hash deterministic and sensitive"
    (Duck_db.row_hash (row 3 "") = Duck_db.row_hash (row 3 "")
     && Duck_db.row_hash (row 3 "") <> Duck_db.row_hash (row 3 "-x"));
  (* ---- (4) large section cell > 1 MiB ---- *)
  check "cell bound widened to 16 MiB"
    (Duck_db.max_cell_bytes = 16 * 1024 * 1024);
  let bpath = Filename.concat dir "big.duck" in
  let pattern n seed =
    let b = Bytes.make n seed in
    Bytes.blit_string "DUCK35MARKER" 0 b (n / 2) 12;
    Bytes.unsafe_to_string b
  in
  let big1 = pattern (3 * 1024 * 1024 + 123) 'a' in
  let big2 = pattern (16 * 1024 * 1024) 'b' in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "sections" [ "id"; "data" ]);
  die (Duck_db.create_index db "sections" "id");
  die (Duck_db.insert db "sections" [ int_cell 1; Text big1 ]);
  die (Duck_db.insert db "sections" [ int_cell 2; Text big2 ]);
  die (Duck_db.insert db "sections" [ int_cell 3; Text "small" ]);
  die (Duck_db.save db bpath);
  let db = die (Duck_db.load bpath) in
  check "3MiB section roundtrip byte-identical"
    (match die (Duck_db.lookup_by db "sections" "id" (int_cell 1)) with
     | [ [ _; Text d ] ] -> d = big1
     | _ -> false);
  check "16MiB section roundtrip byte-identical"
    (match die (Duck_db.lookup_by db "sections" "id" (int_cell 2)) with
     | [ [ _; Text d ] ] -> d = big2
     | _ -> false);
  check "batch lookup with oversized row"
    (match
       die
         (Duck_db.lookup_many_by db "sections" "id"
            [ int_cell 1; int_cell 3 ])
     with
     | [ [ [ _; Text d ] ]; [ [ _; Text "small" ] ] ] -> d = big1
     | _ -> false);
  check "meta reports large text length"
    (match die (Duck_db.lookup_meta_by db "sections" "id" (int_cell 2)) with
     | [ m ] -> (
         match m.Duck_db.meta_cells with
         | [ _; Duck_db.Meta_text_len n ] -> n = 16 * 1024 * 1024
         | _ -> false)
     | _ -> false);
  check "over 16MiB cell rejected, old row kept"
    (is_error
       (Duck_db.update_by_key db "sections" "id" (int_cell 3)
          (fun _ ->
            [ int_cell 3;
              Text (String.make (Duck_db.max_cell_bytes + 1) 'z') ]))
     && match die (Duck_db.lookup_by db "sections" "id" (int_cell 3)) with
        | [ [ _; Text "small" ] ] -> true
        | _ -> false);
  let big1_new = pattern (5 * 1024 * 1024 + 7) 'c' in
  ignore
    (die
       (Duck_db.update_by_key db "sections" "id" (int_cell 1) (fun _ ->
         [ int_cell 1; Text big1_new ])));
  die (Duck_db.save db bpath);
  let db = die (Duck_db.load bpath) in
  check "large section update journal roundtrip"
    (match die (Duck_db.lookup_by db "sections" "id" (int_cell 1)) with
     | [ [ _; Text d ] ] -> d = big1_new
     | _ -> false);
  (* corruption inside a large snapshot cell *)
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "sections" [ "id"; "data" ]);
  die (Duck_db.create_index db "sections" "id");
  die (Duck_db.insert db "sections" [ int_cell 1; Text big1 ]);
  die (Duck_db.insert db "sections" [ int_cell 3; Text "small" ]);
  let bpath2 = Filename.concat dir "big2.duck" in
  die (Duck_db.save db bpath2);
  let bytes = read_file bpath2 in
  let marker = "DUCK35MARKER" in
  let pos =
    let rec find i =
      if String.sub bytes i (String.length marker) = marker then i
      else find (i + 1)
    in
    find 0
  in
  let b = Bytes.of_string bytes in
  Bytes.set b pos 'X';
  write_file bpath2 (Bytes.unsafe_to_string b);
  let db = die (Duck_db.load bpath2) in
  check "corrupt large cell errors on touch"
    (is_error (Duck_db.lookup_by db "sections" "id" (int_cell 1)));
  check "small row still answers beside corrupt large cell"
    (match die (Duck_db.lookup_by db "sections" "id" (int_cell 3)) with
     | [ [ _; Text "small" ] ] -> true
     | _ -> false);
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1
