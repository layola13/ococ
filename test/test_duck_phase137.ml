(* Phase 137: incremental compaction, second substep.
   Phase 136 reused the segment/index frames of untouched
   tables only while they were still lazy: materializing a
   table dropped its snapshot layout, so a long-lived
   process that had read its big tables (the normal OCOC
   shape) re-encoded and re-sorted every one of them at
   every journal compaction, and a db built and saved in
   the same process never reused anything.  This phase
   records each table's base-snapshot layout (segment
   offsets/lengths/row counts/chunk tables, cache
   stripped) when it materializes unchanged and after
   every snapshot rewrite, clears it at every row-mutation
   site, and lets the phase-136 reuse path copy frames of
   materialized-but-unchanged tables too.  No format
   change (DUCKDB7); reused tables keep their in-memory
   rows.  Synthetic data only; never touches a real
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

let build path =
  let db = D.open_db () in
  die (D.create_table db "small" [ "id"; "v" ]);
  die (D.create_table db "big" [ "id"; "body" ]);
  die (D.create_table db "mid" [ "id"; "body" ]);
  die (D.create_table db "plain" [ "id"; "body" ]);
  List.iter
    (fun t -> die (D.create_index db t "id"))
    [ "small"; "big"; "mid" ];
  for i = 0 to 9 do
    die
      (D.insert db "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 2000) ])
  done;
  for i = 0 to 7999 do
    die
      (D.insert db "big"
         [ D.Int (Int64.of_int i); D.Text (body "big" i 400) ])
  done;
  for i = 0 to 1999 do
    die
      (D.insert db "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done;
  for i = 0 to 1999 do
    die
      (D.insert db "plain"
         [ D.Int (Int64.of_int i); D.Text (body "plain" i 200) ])
  done;
  die (D.save db path);
  db

let touch_small db i =
  ignore (die
    (D.update_by_key db "small" "id" (D.Int (Int64.of_int i))
       (fun _ ->
         [ D.Int (Int64.of_int i);
           D.Text (body "smallnew" i 3000) ])))

let () =
  let dir = temp_dir "duck_phase137" in
  let path = Filename.concat dir "db.duck" in
  let db0 = build path in
  Printf.printf "fixture snapshot %d bytes\n%!"
    (Unix.stat path).Unix.st_size;
  (* same-process: tables materialized by construction,
     layout recorded by the first snapshot save *)
  touch_small db0 1;
  die (D.save db0 path);
  die (D.compact db0 path);
  check "same-process compaction reuses materialized tables"
    (match stats db0 with
     | Some s ->
         s.D.cs_reused_tables = 3 && s.D.cs_reused_bytes > 3_000_000
         && s.D.cs_rebuilt_bytes < 400_000
     | None -> false);
  (* cold reopen, materialize the big tables by reading
     them, then a small update + compaction *)
  let db = die (D.load path) in
  check "cold load leaves big lazy"
    (not (D.table_materialized db "big"));
  check "materialize big rows"
    (List.length (die (D.select_all db "big")) = 8000);
  check "materialize mid rows"
    (List.length (die (D.select_all db "mid")) = 2000);
  check "materialize plain rows"
    (List.length (die (D.select_all db "plain")) = 2000);
  touch_small db 3;
  die (D.save db path);
  die (D.compact db path);
  check "materialized unchanged tables reused"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3 && s.D.cs_reused_bytes > 3_000_000
         && s.D.cs_rebuilt_bytes < 400_000
         && s.D.cs_dead_bytes > 0
     | None -> false);
  check "reused tables stay materialized"
    (D.table_materialized db "big"
     && List.length (die (D.select_all db "big")) = 8000);
  (match die (D.lookup_by db "big" "id" (D.Int 7999L)) with
   | [ [ D.Int 7999L; D.Text s ] ] ->
       check "big lookup after reuse" (s = body "big" 7999 400)
   | _ -> check "big lookup after reuse" false);
  let db2 = die (D.load path) in
  check "reloaded data intact"
    (List.length (die (D.select_all db2 "big")) = 8000
     && List.length (die (D.select_all db2 "plain")) = 2000
     && List.nth (die (D.select_all db2 "small")) 3
        = [ D.Int 3L; D.Text (body "smallnew" 3 3000) ]);
  (* second compaction on the same db value: layout must
     have been refreshed to the new inode/offsets *)
  touch_small db 4;
  die (D.save db path);
  die (D.compact db path);
  check "second materialized compaction reuses again"
    (match stats db with
     | Some s -> s.D.cs_reused_tables = 3
     | None -> false);
  (* a mutated materialized table is rebuilt, the rest
     still reused (mid, not big: rebuilding big would
     trip the phase-136 dead-byte reclaim threshold and
     fall back to a full rewrite) *)
  ignore (die
    (D.update_by_key db "mid" "id" (D.Int 7L) (fun _ ->
         [ D.Int 7L; D.Text (body "midnew" 7 200) ])));
  die (D.save db path);
  die (D.compact db path);
  (* small/big/plain reused, mid rebuilt *)
  check "mutated materialized table not reused"
    (match stats db with
     | Some s -> s.D.cs_reused_tables = 3
                  && s.D.cs_rebuilt_bytes > 900_000
     | None -> false);
  let db3 = die (D.load path) in
  check "mid mutation survives compaction"
    (List.nth (die (D.select_all db3 "mid")) 7
     = [ D.Int 7L; D.Text (body "midnew" 7 200) ]);
  (* insert into a materialized table: since phase 142
     the base segments are reused as a prefix (plain
     has no index to rebuild), so the table does not
     count as wholly reused but its segment bytes are
     not rewritten either *)
  die (D.insert db "plain"
         [ D.Int 9000L; D.Text (body "plain" 9000 200) ]);
  die (D.save db path);
  die (D.compact db path);
  (* small/big/mid wholly reused, plain prefix reused *)
  check "inserted-into materialized table prefix reused"
    (match stats db with
     | Some s -> s.D.cs_reused_tables = 3
                  && s.D.cs_partial_reused_bytes > 300_000
                  && s.D.cs_rebuilt_bytes < 900_000
     | None -> false);
  let db4 = die (D.load path) in
  check "plain insert survives compaction"
    (List.length (die (D.select_all db4 "plain")) = 2001);
  (* journal replay delete: the replayed table must not
     be reused (its rows differ from the snapshot) *)
  let dpath = Filename.concat dir "replay.duck" in
  ignore (build dpath);
  let ddb = die (D.load dpath) in
  ignore (die (D.delete_where ddb "mid" (function
    | [ D.Int 0L; _ ] -> true
    | _ -> false)));
  die (D.save ddb dpath);
  let ddb = die (D.load dpath) in
  check "replay delete materialized mid"
    (D.table_materialized ddb "mid");
  ignore (die (D.select_all ddb "big"));
  ignore (die (D.select_all ddb "plain"));
  touch_small ddb 2;
  die (D.save ddb dpath);
  die (D.compact ddb dpath);
  check "replay-deleted table not reused"
    (match stats ddb with
     | Some s -> s.D.cs_reused_tables = 2
     | None -> false);
  let ddb2 = die (D.load dpath) in
  check "replay delete survives compaction"
    (List.length (die (D.select_all ddb2 "mid")) = 1999
     && List.hd (die (D.select_all ddb2 "mid"))
        = [ D.Int 1L; D.Text (body "mid" 1 200) ]);
  (* segment corrupted on disk after materialization:
     the reuse copy must fail checksum verification with
     the historical message, file and journal untouched *)
  let cpath = Filename.concat dir "corrupt.duck" in
  ignore (build cpath);
  let cdb = die (D.load cpath) in
  ignore (die (D.select_all cdb "big"));
  ignore (die (D.select_all cdb "mid"));
  ignore (die (D.select_all cdb "plain"));
  touch_small cdb 5;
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
       check "corrupt materialized segment fails compaction"
         (contains e "frame checksum mismatch")
   | Ok () ->
       check "corrupt materialized segment fails compaction" false);
  check "failed compaction leaves file untouched"
    (file_bytes cpath = before);
  let frames, _ = D.journal_stats cdb in
  check "failed compaction keeps journal" (frames > 0);
  check "failed compaction records no stats"
    (D.last_compaction_stats cdb = None);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
