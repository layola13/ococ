(* Phase 226: memory ninth cut -- cold loader page
   eviction, lazy chunk tables (lazy open), index
   arena first-chunk cap, checkpoint threshold knob.
   These fixtures pin the semantics that must not
   move: an indexed (packed-segment) table reloads
   and answers point lookups across segments without
   the chunk tables resident, a checkpoint after
   reload rewrites the directory from lazily fetched
   tables and stays correct in-process and after
   reload, appends after that checkpoint fold in,
   drop_cold_pages is residency-only, and the
   threshold knob parses/clamps as documented.
   Synthetic data only. *)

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

let must = function
  | Ok () -> ()
  | Error e -> failwith e.D.message

let diec = function Ok x -> x | Error e -> failwith e.D.message

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck226-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let body = String.make 190 'x'
let key i = Printf.sprintf "k%08d" i
let row i = [ D.Text (key i); D.Text body; D.Int (Int64.of_int i) ]

let lookup db i =
  diec (D.lookup_by_classified db "t" "id" (D.Text (key i)))

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = tmpdir "main" in
  let path = Filename.concat dir "lazy.duck" in
  (* indexed table: packed segments + chunk tables *)
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  (match D.create_index db "t" "id" with
   | Ok () -> ()
   | Error m -> failwith m);
  for i = 0 to 19999 do
    must (D.insert_classified db "t" (row i))
  done;
  must (D.save_classified db path);
  (* reload: chunk tables stay in the directory *)
  let db2 = diec (D.load_classified path) in
  check "indexed reload row count" (D.table_row_count db2 "t" = 20000);
  check "lazy point lookup first" (lookup db2 0 = [ row 0 ]);
  check "lazy point lookup middle" (lookup db2 10000 = [ row 10000 ]);
  check "lazy point lookup last" (lookup db2 19999 = [ row 19999 ]);
  check "lazy point lookup miss"
    (diec (D.lookup_by_classified db2 "t" "id" (D.Text "k99999999"))
     = []);
  check "one index block cached after point lookups"
    (D.index_blocks_cached db2 "t" "id" <= 4);
  (* live-heap bound: open + point must not retain the
     chunk tables or a whole-index arena chunk *)
  let db3 = diec (D.load_classified path) in
  Gc.compact ();
  let live0 = (Gc.stat ()).Gc.live_words in
  ignore (lookup db3 12345);
  let live1 = (Gc.stat ()).Gc.live_words in
  check "open+point live heap stays bounded"
    (live1 - live0 < 64 * 1024);
  (* checkpoint after reload: planner fetches chunk
     tables lazily, post-save records stay lazy *)
  for i = 20000 to 22999 do
    must (D.insert_classified db2 "t" (row i))
  done;
  check "checkpoint after lazy reload"
    (diec
       (D.save_checkpoint_evict_classified db2 path
          ~threshold_bytes:(256 * 1024)));
  check "point lookup after checkpoint (old row)"
    (lookup db2 42 = [ row 42 ]);
  check "point lookup after checkpoint (new row)"
    (lookup db2 22999 = [ row 22999 ]);
  let db4 = diec (D.load_classified path) in
  check "reload after checkpoint count"
    (D.table_row_count db4 "t" = 23000);
  check "reload after checkpoint lookup"
    (lookup db4 20001 = [ row 20001 ]);
  (* second checkpoint round over the lazy records *)
  for i = 23000 to 25999 do
    must (D.insert_classified db4 "t" (row i))
  done;
  check "second checkpoint over lazy records"
    (diec
       (D.save_checkpoint_evict_classified db4 path
          ~threshold_bytes:(256 * 1024)));
  check "lookup after second checkpoint"
    (lookup db4 7 = [ row 7 ] && lookup db4 25999 = [ row 25999 ]);
  let db5 = diec (D.load_classified path) in
  check "final reload count and lookup"
    (D.table_row_count db5 "t" = 26000
     && lookup db5 25999 = [ row 25999 ]);
  (* integrity over lazily fetched chunk tables *)
  check "integrity ok over lazy chunk tables"
    (match D.integrity_check_file path with
     | Ok r -> r.D.ir_ok && D.integrity_report_to_lines r = [ "ok" ]
     | Error _ -> false);
  (* reused-table regression: a second indexed table
     stays lazy across a compaction that moves the
     directory; its chunk-table offsets must be
     repointed, not left at the old directory *)
  let path2 = Filename.concat dir "reuse.duck" in
  let rdb = D.open_db () in
  must (D.create_table_classified rdb "a" [ "id"; "body"; "n" ]);
  must (D.create_table_classified rdb "b" [ "id"; "body"; "n" ]);
  List.iter
    (fun t ->
      match D.create_index rdb t "id" with
      | Ok () -> ()
      | Error m -> failwith m)
    [ "a"; "b" ];
  for i = 0 to 4999 do
    must (D.insert_classified rdb "a" (row i));
    must (D.insert_classified rdb "b" (row i))
  done;
  must (D.save_classified rdb path2);
  let rdb2 = diec (D.load_classified path2) in
  for i = 5000 to 5099 do
    must (D.insert_classified rdb2 "a" (row i))
  done;
  must (D.save_classified rdb2 path2);
  must (D.compact_classified rdb2 path2);
  check "reused lazy table lookup after compact"
    (diec (D.lookup_by_classified rdb2 "b" "id" (D.Text (key 42)))
     = [ row 42 ]
     && diec
          (D.lookup_by_classified rdb2 "b" "id" (D.Text (key 4999)))
        = [ row 4999 ]
     && diec
          (D.lookup_by_classified rdb2 "a" "id" (D.Text (key 5099)))
        = [ row 5099 ]);
  (* drop_cold_pages: residency-only, idempotent *)
  let dropped1 = D.drop_cold_pages () in
  let dropped2 = D.drop_cold_pages () in
  check "drop_cold_pages non-negative"
    (dropped1 >= 0 && dropped2 >= 0);
  check "lookup still works after drop_cold_pages"
    (lookup db5 123 = [ row 123 ]);
  (* checkpoint threshold knob *)
  Unix.putenv "OPENCODE_DUCK_CHECKPOINT_BYTES" "";
  check "threshold knob empty keeps default"
    (Duck_serve.checkpoint_threshold_bytes () = 256 * 1024);
  Unix.putenv "OPENCODE_DUCK_CHECKPOINT_BYTES" "1048576";
  check "threshold knob honours value"
    (Duck_serve.checkpoint_threshold_bytes () = 1048576);
  Unix.putenv "OPENCODE_DUCK_CHECKPOINT_BYTES" "100";
  check "threshold knob rejects below floor"
    (Duck_serve.checkpoint_threshold_bytes () = 256 * 1024);
  Unix.putenv "OPENCODE_DUCK_CHECKPOINT_BYTES" "999999999";
  check "threshold knob rejects above cap"
    (Duck_serve.checkpoint_threshold_bytes () = 256 * 1024);
  Unix.putenv "OPENCODE_DUCK_CHECKPOINT_BYTES" "banana";
  check "threshold knob rejects garbage"
    (Duck_serve.checkpoint_threshold_bytes () = 256 * 1024);
  Unix.putenv "OPENCODE_DUCK_CHECKPOINT_BYTES" "";
  Printf.printf "phase226 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
