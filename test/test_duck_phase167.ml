(* Phase 167: Duck_db ANALYZE / EXPLAIN QUERY PLAN API
   -- sqlite planner statistics over the typed store.
   Before this phase there was no statistics or plan
   surface at all: [lookup_by] silently chose the
   declared index when one existed and scanned
   otherwise, with no way to ask which, how many rows
   it expected, or to collect the distribution.
   [analyze db ?table ()] collects per-index statistics
   (row count, distinct values, NULLs, average rows
   per value) into the [sqlite_stat1] table exactly
   as sqlite's ANALYZE does, so the statistics persist
   through the ordinary save/load/journal machinery
   and appear in dumps; [explain_query_plan db table
   ?column ?key ()] answers sqlite's EXPLAIN QUERY
   PLAN shape (SCAN / SEARCH ... USING INDEX) with a
   row estimate from fresh statistics, and says so
   when statistics are missing or stale (the table
   mutated since ANALYZE) instead of inventing a
   number.  Synthetic data only. *)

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

let msg_has needle = function
  | Error e ->
      let s = e.D.message in
      let rec find i =
        i + String.length needle <= String.length s
        && (String.sub s i (String.length needle) = needle
           || find (i + 1))
      in
      find 0
  | Ok _ -> false

let detail_has needle plan =
  List.exists
    (fun s ->
      let rec find i =
        i + String.length needle <= String.length s
        && (String.sub s i (String.length needle) = needle
           || find (i + 1))
      in
      find 0)
    plan.D.plan_detail

let () =
  let dir = temp_dir "duck_phase167" in
  let path = Filename.concat dir "main.duck" in
  let db = D.open_db () in
  die (D.create_table db "t" [ "id"; "grp"; "body" ]);
  (* 100 rows: grp cycles over 4 values (25 each),
     id unique, body has 10 NULLs *)
  for i = 1 to 100 do
    die
      (D.insert db "t"
         [ D.Int (Int64.of_int i);
           D.Text ("g" ^ string_of_int (i mod 4));
           (if i mod 10 = 0 then D.Null
            else D.Text ("b" ^ string_of_int i)) ])
  done;
  die (D.create_table db "plain" [ "k" ]);
  die (D.insert db "plain" [ D.Text "x" ]);
  (* ---- before ANALYZE: no stats, honest plans ---- *)
  check "no index stats before analyze"
    (D.index_stats db = []);
  let p_scan = die_c (D.explain_query_plan_classified db "t" ()) in
  check "no-column plan is a full scan"
    (p_scan.D.plan_access = D.Full_scan
    && p_scan.D.plan_table_rows = 100
    && p_scan.D.plan_estimated_rows = 100
    && detail_has "SCAN t" p_scan);
  let p_noidx =
    die_c
      (D.explain_query_plan_classified db "t" ~column:"grp" ())
  in
  check "unindexed column plan scans and says no index"
    (p_noidx.D.plan_access = D.Full_scan
    && detail_has "SCAN t" p_noidx
    && detail_has "no index" p_noidx);
  die (D.create_index db "t" "grp");
  die (D.create_index db "t" "id");
  let p_nostat =
    die_c
      (D.explain_query_plan_classified db "t" ~column:"grp" ())
  in
  check "indexed plan without stats searches, estimate = rows"
    (p_nostat.D.plan_access = D.Index_lookup
    && detail_has "SEARCH t USING INDEX" p_nostat
    && detail_has "grp=?" p_nostat
    && p_nostat.D.plan_estimated_rows = 100
    && detail_has "ANALYZE" p_nostat
    && not p_nostat.D.plan_stats_fresh);
  check "explain unknown table refused (sqlite shape)"
    (msg_has "no such table: nope"
       (D.explain_query_plan_classified db "nope" ()));
  check "explain unknown column refused (sqlite shape)"
    (msg_has "no such column: t.nope"
       (D.explain_query_plan_classified db "t" ~column:"nope" ()));
  check "analyze unknown table refused (sqlite shape)"
    (msg_has "no such table: nope"
       (D.analyze_classified db ~table:"nope" ()));
  (* ---- ANALYZE collects statistics ---- *)
  let stats = die_c (D.analyze_classified db ()) in
  check "analyze returns one stat per declared index"
    (List.length stats = 2);
  let grp_stat =
    List.find (fun s -> s.D.stat_column = "grp") stats
  in
  check "grp stat: rows/distinct/nulls/avg"
    (grp_stat.D.stat_table = "t"
    && grp_stat.D.stat_rows = 100
    && grp_stat.D.stat_distinct = 4
    && grp_stat.D.stat_nulls = 0
    && grp_stat.D.stat_avg_rows = 25.0);
  let id_stat =
    List.find (fun s -> s.D.stat_column = "id") stats
  in
  check "id stat: unique column avg 1"
    (id_stat.D.stat_distinct = 100
    && id_stat.D.stat_avg_rows = 1.0);
  check "index_stats reads back what analyze wrote"
    (List.length (D.index_stats db) = 2);
  check "sqlite_stat1 table exists like sqlite"
    (List.length (die (D.select_all db "sqlite_stat1")) >= 2);
  let p_grp =
    die_c
      (D.explain_query_plan_classified db "t" ~column:"grp" ())
  in
  check "fresh stats drive the estimate (avg rows per value)"
    (p_grp.D.plan_access = D.Index_lookup
    && p_grp.D.plan_estimated_rows = 25
    && p_grp.D.plan_stats_fresh);
  let p_id =
    die_c
      (D.explain_query_plan_classified db "t" ~column:"id"
         ~key:(D.Int 42L) ())
  in
  check "unique-index plan estimates one row"
    (p_id.D.plan_estimated_rows = 1 && p_id.D.plan_stats_fresh);
  (* ---- persistence: stats survive save/load ---- *)
  die (D.save db path);
  let db2 = die (D.load path) in
  check "stats persist across save/load"
    (List.length (D.index_stats db2) = 2);
  let p2 =
    die_c
      (D.explain_query_plan_classified db2 "t" ~column:"grp" ())
  in
  check "loaded stats are fresh and used"
    (p2.D.plan_estimated_rows = 25 && p2.D.plan_stats_fresh);
  (* ---- invalidation: mutation makes stats stale ---- *)
  for i = 101 to 200 do
    die
      (D.insert db2 "t"
         [ D.Int (Int64.of_int i);
           D.Text ("g" ^ string_of_int (i mod 4));
           D.Text "x" ])
  done;
  let p_stale =
    die_c
      (D.explain_query_plan_classified db2 "t" ~column:"grp" ())
  in
  check "mutation after analyze marks stats stale"
    (not p_stale.D.plan_stats_fresh
    && detail_has "stale" p_stale
    && p_stale.D.plan_table_rows = 200);
  let stats2 = die_c (D.analyze_classified db2 ~table:"t" ()) in
  check "re-analyze refreshes one table's stats"
    (List.length stats2 = 2
    && (List.find (fun s -> s.D.stat_column = "grp") stats2)
         .D.stat_rows
       = 200);
  let p_fresh =
    die_c
      (D.explain_query_plan_classified db2 "t" ~column:"grp" ())
  in
  check "refreshed stats estimate the new average"
    (p_fresh.D.plan_stats_fresh
    && p_fresh.D.plan_estimated_rows = 50);
  (* delete also invalidates *)
  let removed =
    die
      (D.delete_where db2 "t" (function
        | [ D.Int n; _; _ ] -> n > 150L
        | _ -> false))
  in
  check "delete for invalidation" (removed = 50);
  let p_stale2 =
    die_c
      (D.explain_query_plan_classified db2 "t" ~column:"grp" ())
  in
  check "delete after analyze marks stats stale"
    (not p_stale2.D.plan_stats_fresh);
  (* ---- analyze scope + empty/unindexed tables ---- *)
  let db3 = D.open_db () in
  die (D.create_table db3 "e" [ "a"; "b" ]);
  die (D.create_index db3 "e" "a");
  let estats = die_c (D.analyze_classified db3 ()) in
  check "empty table analyzes to zero rows"
    (List.length estats = 1
    && (List.hd estats).D.stat_rows = 0
    && (List.hd estats).D.stat_distinct = 0);
  let p_empty =
    die_c
      (D.explain_query_plan_classified db3 "e" ~column:"a" ())
  in
  check "empty indexed plan estimates zero"
    (p_empty.D.plan_estimated_rows = 0
    && p_empty.D.plan_stats_fresh);
  die (D.create_table db3 "noidx" [ "k" ]);
  die (D.insert db3 "noidx" [ D.Null ]);
  die (D.insert db3 "noidx" [ D.Text "v" ]);
  let nstats = die_c (D.analyze_classified db3 ~table:"noidx" ()) in
  check "unindexed table analyzes to no index stats"
    (nstats = []);
  (* NULL counting on an indexed column *)
  die (D.create_index db3 "noidx" "k");
  let kstats = die_c (D.analyze_classified db3 ~table:"noidx" ()) in
  check "nulls counted, distinct excludes null"
    (List.length kstats = 1
    && (List.hd kstats).D.stat_nulls = 1
    && (List.hd kstats).D.stat_distinct = 1
    && (List.hd kstats).D.stat_rows = 2);
  (* ---- drop stats (sqlite: ANALYZE sqlite_schema) ---- *)
  die_c (D.drop_stats_classified db3);
  check "drop_stats clears index stats" (D.index_stats db3 = []);
  let p_dropped =
    die_c
      (D.explain_query_plan_classified db3 "noidx" ~column:"k" ())
  in
  check "plan after drop has no fresh stats"
    (not p_dropped.D.plan_stats_fresh);
  (* string twins *)
  check "string twins carry messages"
    (D.analyze db3 ~table:"nope" ()
     = Error "no such table: nope"
    && D.explain_query_plan db3 "nope" ()
       = Error "no such table: nope");
  check "analyze string twin ok"
    (match D.analyze db3 () with Ok _ -> true | Error _ -> false);
  (* ---- savepoint interaction: analyze rolls back ---- *)
  let db4 = D.open_db () in
  die (D.create_table db4 "t" [ "id" ]);
  die (D.insert db4 "t" [ D.Int 1L ]);
  die (D.create_index db4 "t" "id");
  die (D.savepoint db4 "s");
  ignore (die_c (D.analyze_classified db4 ()));
  check "stats visible inside savepoint"
    (List.length (D.index_stats db4) = 1);
  die (D.rollback_to db4 "s");
  check "analyze rolled back with savepoint"
    (D.index_stats db4 = []);
  die (D.release db4 "s");
  (* ---- lock reentrancy ---- *)
  D.with_lock db4 (fun () ->
      ignore (die_c (D.analyze_classified db4 ()));
      ignore
        (die_c
           (D.explain_query_plan_classified db4 "t" ~column:"id"
              ())));
  check "analyze/explain reentrant under with_lock"
    (List.length (D.index_stats db4) = 1);
  Printf.printf "phase167: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
