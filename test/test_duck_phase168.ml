(* Phase 168: Duck_db REINDEX API -- sqlite REINDEX
   semantics over the declared key indexes.
   Before this phase there was no reindex surface at
   all: a corrupted persisted index frame made
   [lookup_by] fail with a corrupt-file error and the
   only repair was the phase-160 salvage/recover path
   into a new file.  [reindex db ?name ()] mirrors
   sqlite: no name rebuilds every declared index, a
   table name rebuilds that table's indexes, an index
   name (idx_<table>_<column>, the phase-167 naming)
   rebuilds just that one; an unknown name answers
   sqlite's "unable to identify the object to be
   reindexed".  Rebuilding drops the persisted index
   frame and the in-memory cache and rescans the
   table, so a corrupt index frame is repaired in
   place; the next [save] rewrites the snapshot with
   a fresh index frame instead of journal-appending
   past the corrupt one.  ANALYZE statistics are
   untouched, exactly as sqlite's REINDEX leaves
   sqlite_stat1 alone.  Synthetic data only. *)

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

let die_c = function
  | Ok x -> x
  | Error e -> failwith e.D.message

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let file_bytes path =
  let ic = open_in_bin path in
  let s = In_channel.input_all ic in
  close_in ic;
  s

let write_bytes path s =
  let oc = open_out_bin path in
  output_string oc s;
  close_out oc

let ids_of rows =
  List.filter_map
    (function D.Int n :: _ -> Some (Int64.to_int n) | _ -> None)
    rows

let () =
  let dir = temp_dir "duck_phase168" in
  let path = Filename.concat dir "main.duck" in
  let db = D.open_db () in
  die (D.create_table db "t" [ "id"; "grp"; "body" ]);
  for i = 1 to 100 do
    die
      (D.insert db "t"
         [ D.Int (Int64.of_int i);
           D.Text ("g" ^ string_of_int (i mod 4));
           D.Text ("b" ^ string_of_int i) ])
  done;
  die (D.create_index db "t" "grp");
  die (D.create_index db "t" "id");
  die (D.create_table db "plain" [ "k" ]);
  die (D.insert db "plain" [ D.Text "x" ]);
  die (D.create_table db "u" [ "k"; "v" ]);
  die (D.insert db "u" [ D.Text "a"; D.Int 1L ]);
  die (D.create_index db "u" "k");
  let grp_before =
    ids_of (die (D.lookup_by db "t" "grp" (D.Text "g1")))
  in
  check "healthy lookup before reindex"
    (List.length grp_before = 25);
  (* ---- unknown / empty names: sqlite shape ---- *)
  check "unknown name refused (sqlite shape)"
    (match D.reindex_classified db ~name:"nope" () with
     | Error e ->
         e.D.kind = D.Other_error
         && e.D.message
            = "unable to identify the object to be reindexed"
     | Ok _ -> false);
  check "empty name refused (sqlite shape)"
    (match D.reindex db ~name:"" () with
     | Error m ->
         m = "unable to identify the object to be reindexed"
     | Ok _ -> false);
  (* ---- single index by name ---- *)
  let r = die_c (D.reindex_classified db ~name:"idx_t_grp" ()) in
  check "reindex one index by name"
    (r.D.reindex_indexes = [ "idx_t_grp" ]
    && r.D.reindex_rows = 100);
  check "lookup identical after single reindex"
    (ids_of (die (D.lookup_by db "t" "grp" (D.Text "g1")))
     = grp_before);
  let r = die_c (D.reindex_classified db ~name:"IDX_T_ID" ()) in
  check "index name is case-insensitive (sqlite)"
    (r.D.reindex_indexes = [ "idx_t_id" ]
    && r.D.reindex_rows = 100);
  (* ---- whole table by name ---- *)
  let r = die_c (D.reindex_classified db ~name:"T" ()) in
  check "reindex table rebuilds its indexes"
    (r.D.reindex_indexes = [ "idx_t_grp"; "idx_t_id" ]
    && r.D.reindex_rows = 200);
  check "lookup identical after table reindex"
    (ids_of (die (D.lookup_by db "t" "grp" (D.Text "g1")))
     = grp_before
    && ids_of (die (D.lookup_by db "t" "id" (D.Int 42L)))
       = [ 42 ]);
  let r = die_c (D.reindex_classified db ~name:"plain" ()) in
  check "table without indexes reindexes to nothing"
    (r.D.reindex_indexes = [] && r.D.reindex_rows = 0);
  (* ---- all indexes, no name ---- *)
  let r = die_c (D.reindex_classified db ()) in
  check "reindex all rebuilds every declared index"
    (r.D.reindex_indexes
     = [ "idx_t_grp"; "idx_t_id"; "idx_u_k" ]
    && r.D.reindex_rows = 201);
  check "string twin ok"
    (match D.reindex db () with Ok _ -> true | Error _ -> false);
  let empty = D.open_db () in
  let r = die_c (D.reindex_classified empty ()) in
  check "reindex empty db is a no-op"
    (r.D.reindex_indexes = [] && r.D.reindex_rows = 0);
  (* ---- duplicate and NULL keys ---- *)
  let dbn = D.open_db () in
  die (D.create_table dbn "n" [ "k"; "v" ]);
  List.iter
    (fun k -> die (D.insert dbn "n" [ k; D.Int 0L ]))
    [ D.Null; D.Null; D.Text "a"; D.Text "a"; D.Text "b" ];
  die (D.create_index dbn "n" "k");
  let r = die_c (D.reindex_classified dbn ~name:"n" ()) in
  check "null/duplicate keys all rebuilt"
    (r.D.reindex_rows = 5
    && List.length (die (D.lookup_by dbn "n" "k" D.Null)) = 2
    && List.length (die (D.lookup_by dbn "n" "k" (D.Text "a")))
       = 2);
  (* ---- ANALYZE statistics untouched (sqlite) ---- *)
  ignore (die_c (D.analyze_classified db ()));
  let stats_before = D.index_stats db in
  ignore (die_c (D.reindex_classified db ~name:"t" ()));
  check "reindex leaves analyze statistics alone"
    (D.index_stats db = stats_before
    && List.length stats_before = 3);
  let plan =
    die_c
      (D.explain_query_plan_classified db "t" ~column:"grp" ())
  in
  check "statistics still fresh after reindex"
    (plan.D.plan_stats_fresh
    && plan.D.plan_estimated_rows = 25);
  (* ---- healthy persistence round trip ---- *)
  die (D.save db path);
  let db2 = die (D.load path) in
  check "loaded lookup healthy"
    (ids_of (die (D.lookup_by db2 "t" "grp" (D.Text "g1")))
     = grp_before);
  ignore (die_c (D.reindex_classified db2 ~name:"t" ()));
  check "lookup identical after loaded reindex"
    (ids_of (die (D.lookup_by db2 "t" "grp" (D.Text "g1")))
     = grp_before);
  (* insert over the lazy snapshot, then reindex *)
  die
    (D.insert db2 "t"
       [ D.Int 101L; D.Text "g1"; D.Text "new" ]);
  ignore (die_c (D.reindex_classified db2 ~name:"idx_t_grp" ()));
  check "overlay row found after reindex"
    (ids_of (die (D.lookup_by db2 "t" "grp" (D.Text "g1")))
     = grp_before @ [ 101 ]);
  die (D.save db2 path);
  let db3 = die (D.load path) in
  check "reindexed state persists across save/load"
    (ids_of (die (D.lookup_by db3 "t" "grp" (D.Text "g1")))
     = grp_before @ [ 101 ]
    && ids_of (die (D.lookup_by db3 "t" "id" (D.Int 101L)))
       = [ 101 ]);
  check "integrity ok after reindex save"
    (die_c (D.integrity_check_file path)).D.ir_ok;
  (* ---- corrupt persisted index frame repair ---- *)
  let spath = Filename.concat dir "solo.duck" in
  let sdb = D.open_db () in
  die (D.create_table sdb "solo" [ "id"; "grp"; "body" ]);
  die (D.create_index sdb "solo" "id");
  die (D.create_index sdb "solo" "grp");
  for i = 0 to 99 do
    die
      (D.insert sdb "solo"
         [ D.Int (Int64.of_int i);
           D.Text ("g" ^ string_of_int (i mod 4));
           D.Text (Printf.sprintf "solo-%06d-wwwwwwww" i) ])
  done;
  die (D.save sdb spath);
  let snap = file_bytes spath in
  (* indexes sit after segments; the last index frame
     (idx_solo_grp) ends the snapshot, trailer 8 bytes *)
  let data = Bytes.of_string snap in
  let at = Bytes.length data - 20 in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 0xff));
  write_bytes spath (Bytes.unsafe_to_string data);
  let cdb = die (D.load spath) in
  check "corrupt index frame: lookup errors"
    (match D.lookup_by cdb "solo" "grp" (D.Text "g1") with
     | Error _ -> true
     | Ok _ -> false);
  check "corrupt index frame: table rows intact"
    (List.length (die (D.select_all cdb "solo")) = 100);
  check "unknown reindex does not repair"
    (match D.reindex cdb ~name:"nope" () with
     | Error _ ->
         (match D.lookup_by cdb "solo" "grp" (D.Text "g1") with
          | Error _ -> true
          | Ok _ -> false)
     | Ok _ -> false);
  (* rebuilding the other index leaves the corrupt one *)
  ignore (die_c (D.reindex_classified cdb ~name:"idx_solo_id" ()));
  check "reindex of sibling does not repair corrupt index"
    (match D.lookup_by cdb "solo" "grp" (D.Text "g1") with
     | Error _ -> true
     | Ok _ -> false);
  check "sibling lookup works"
    (ids_of (die (D.lookup_by cdb "solo" "id" (D.Int 42L)))
     = [ 42 ]);
  let r = die_c (D.reindex_classified cdb ~name:"solo" ()) in
  check "table reindex rebuilds both indexes"
    (r.D.reindex_indexes = [ "idx_solo_id"; "idx_solo_grp" ]
    && r.D.reindex_rows = 200);
  check "corrupt index repaired: lookup correct"
    (List.length (die (D.lookup_by cdb "solo" "grp" (D.Text "g1")))
     = 25
    && ids_of (die (D.lookup_by cdb "solo" "grp" (D.Text "g1")))
       = List.filter (fun i -> i mod 4 = 1)
           (List.init 100 (fun i -> i)));
  check "repaired index: missing key is empty"
    (die (D.lookup_by cdb "solo" "grp" (D.Text "nope")) = []);
  (* save must rewrite the snapshot, not append past the
     corrupt frame: a plain save after reindex repairs
     the file itself *)
  die (D.save cdb spath);
  let rdb = die (D.load spath) in
  check "repair persists: reload lookup correct"
    (List.length (die (D.lookup_by rdb "solo" "grp" (D.Text "g1")))
     = 25);
  check "repair persists: integrity ok"
    (die_c (D.integrity_check_file spath)).D.ir_ok;
  (* ---- savepoint interaction ---- *)
  die (D.savepoint rdb "s");
  ignore (die_c (D.reindex_classified rdb ()));
  die (D.rollback_to rdb "s");
  check "lookup correct after reindex rollback"
    (List.length (die (D.lookup_by rdb "solo" "grp" (D.Text "g1")))
     = 25);
  die (D.release rdb "s");
  die (D.save rdb spath);
  let rdb2 = die (D.load spath) in
  check "save after rolled-back reindex stays healthy"
    (List.length
       (die (D.lookup_by rdb2 "solo" "grp" (D.Text "g1")))
     = 25
    && (die_c (D.integrity_check_file spath)).D.ir_ok);
  (* ---- lock reentrancy ---- *)
  D.with_lock rdb2 (fun () ->
      ignore (die_c (D.reindex_classified rdb2 ~name:"solo" ())));
  check "reindex reentrant under with_lock"
    (List.length
       (die (D.lookup_by rdb2 "solo" "grp" (D.Text "g1")))
     = 25);
  Printf.printf "phase168: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
