(* Phase 142: incremental compaction, seventh substep.
   Phases 136-141 reuse the frames of untouched tables,
   but a table that only grew by appends -- the normal
   OCOC shape, new messages landing in the largest
   table -- still had every segment re-encoded and
   rewritten at compaction, even though its base
   segments are a byte-identical prefix of the new
   table.  This phase reuses those prefix segment
   frames verbatim at their old offsets (kernel copy,
   fingerprint verify-skip and hole punching apply as
   before), writes only the appended rows as new
   segment(s) past the old snapshot end, and rebuilds
   the table's indexes (their entries cover the new
   rows too).  Any non-append mutation (update, delete,
   keyed batch, schema reconcile) clears the recorded
   base layout exactly as phase 137, so a mutated table
   is rebuilt whole; segment fragmentation from
   repeated append rounds is bounded by regrouping
   once the segment count drifts too far past the
   canonical grouping.  [last_compaction_stats] reports
   the prefix-reused segment bytes separately.
   No format change (DUCKDB7).  Synthetic data only;
   never touches a real opencode.db. *)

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
         dead %d kernel_copied %d verify_skipped %d \
         hole_punched %d partial %d\n%!"
        s.D.cs_reused_tables s.D.cs_reused_bytes
        s.D.cs_rebuilt_bytes s.D.cs_dead_bytes
        s.D.cs_kernel_copied_bytes
        s.D.cs_verify_skipped_bytes
        s.D.cs_hole_punched_bytes
        s.D.cs_partial_reused_bytes;
      Some s
  | None -> None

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
  for i = 0 to 2999 do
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

let append_mid db first count =
  for i = first to first + count - 1 do
    die
      (D.insert db "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done

let lookup_ok db table i len =
  match die (D.lookup_by db table "id" (D.Int (Int64.of_int i))) with
  | [ [ D.Int j; D.Text s ] ] ->
      j = Int64.of_int i && s = body table i len
  | _ -> false

let corrupt_marker path marker =
  let data = Bytes.of_string (file_bytes path) in
  let rec find i =
    if Bytes.sub_string data i (String.length marker) = marker
    then i
    else find (i + 1)
  in
  let at = find 0 in
  Bytes.set data (at + 20)
    (Char.chr (Char.code (Bytes.get data (at + 20)) lxor 1));
  write_bytes path (Bytes.unsafe_to_string data)

let () =
  let dir = temp_dir "duck_phase142" in
  let path = Filename.concat dir "db.duck" in
  let db = build path in
  let size0 = (Unix.stat path).Unix.st_size in
  Printf.printf "fixture snapshot %d bytes\n%!" size0;
  (* same-process append to a materialized indexed
     table, compacted with the inserts still pending
     in the journal: mid's three base segments
     (~630 KiB) are a prefix of the new table *)
  append_mid db 3000 10;
  die (D.compact db path);
  check "append compaction reuses prefix segments"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_partial_reused_bytes > 500_000
         && s.D.cs_rebuilt_bytes < 350_000
         && s.D.cs_kernel_copied_bytes = s.D.cs_reused_bytes
     | None -> false);
  check "append compaction file growth is append-sized"
    ((Unix.stat path).Unix.st_size - size0 < 150_000);
  check "old and appended rows lookup"
    (lookup_ok db "mid" 42 200 && lookup_ok db "mid" 3009 200
     && lookup_ok db "big" 4242 400);
  let db2 = die (D.load path) in
  check "reload after prefix reuse"
    (List.length (die (D.select_all db2 "mid")) = 3010
     && lookup_ok db2 "mid" 0 200
     && lookup_ok db2 "mid" 3009 200
     && List.length (die (D.select_all db2 "big")) = 8000);
  (* second append round on the same db value: the
     refreshed layout (prefix + appended segment) is
     itself the next prefix *)
  append_mid db 3010 10;
  die (D.save db path);
  die (D.compact db path);
  check "second append round reuses prefix again"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_partial_reused_bytes > 500_000
         && s.D.cs_rebuilt_bytes < 350_000
     | None -> false);
  (* cold load: appends land in the lazy overlay;
     compaction reuses the prefix segments and big
     stays lazy *)
  let cpath = Filename.concat dir "cold.duck" in
  ignore (build cpath);
  let cdb = die (D.load cpath) in
  append_mid cdb 3000 10;
  die (D.save cdb cpath);
  die (D.compact cdb cpath);
  check "cold-load append reuses prefix segments"
    (match stats cdb with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_partial_reused_bytes > 500_000
         && s.D.cs_verify_skipped_bytes = 0
     | None -> false);
  check "big stayed lazy through cold append compaction"
    (not (D.table_materialized cdb "big"));
  check "cold append data intact"
    (lookup_ok cdb "mid" 42 200 && lookup_ok cdb "mid" 3009 200);
  (* journal replay append: inserts replay into the
     overlay on reload, then compaction still reuses *)
  let rpath = Filename.concat dir "replay.duck" in
  ignore (build rpath);
  let rdb = die (D.load rpath) in
  append_mid rdb 3000 10;
  die (D.save rdb rpath);
  let rdb = die (D.load rpath) in
  die (D.compact rdb rpath);
  check "replayed append reuses prefix segments"
    (match stats rdb with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_partial_reused_bytes > 500_000
     | None -> false);
  check "replayed append data intact"
    (List.length (die (D.select_all rdb "mid")) = 3010
     && lookup_ok rdb "mid" 3009 200);
  (* append then update an existing row: the prefix is
     no longer byte-identical, the table rebuilds
     whole and no partial reuse is claimed *)
  let upath = Filename.concat dir "update.duck" in
  let udb = build upath in
  append_mid udb 3000 10;
  ignore
    (die
       (D.update_by_key udb "mid" "id" (D.Int 7L) (fun _ ->
            [ D.Int 7L; D.Text (body "midnew" 7 200) ])));
  die (D.save udb upath);
  die (D.compact udb upath);
  check "append plus update rebuilds whole table"
    (match stats udb with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_partial_reused_bytes = 0
         && s.D.cs_rebuilt_bytes > 600_000
     | None -> false);
  let udb2 = die (D.load upath) in
  check "update survives compaction"
    (List.nth (die (D.select_all udb2 "mid")) 7
     = [ D.Int 7L; D.Text (body "midnew" 7 200) ]
     && List.length (die (D.select_all udb2 "mid")) = 3010);
  (* append to an unindexed table: segment prefix
     reuse with no index to rebuild *)
  let ppath = Filename.concat dir "plain.duck" in
  let pdb = build ppath in
  die
    (D.insert pdb "plain"
       [ D.Int 9000L; D.Text (body "plain" 9000 200) ]);
  die (D.save pdb ppath);
  die (D.compact pdb ppath);
  check "unindexed append reuses prefix segments"
    (match stats pdb with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_partial_reused_bytes > 300_000
         && s.D.cs_rebuilt_bytes < 350_000
     | None -> false);
  let pdb2 = die (D.load ppath) in
  check "unindexed append data intact"
    (List.length (die (D.select_all pdb2 "plain")) = 2001);
  (* corrupt prefix segment on disk after append: the
     fingerprint no longer matches, verification runs
     and fails before the rename, file and journal
     untouched *)
  let xpath = Filename.concat dir "corrupt.duck" in
  let xdb = build xpath in
  append_mid xdb 3000 10;
  die (D.save xdb xpath);
  corrupt_marker xpath "mid-000042-";
  let before = file_bytes xpath in
  (match D.compact xdb xpath with
   | Error e ->
       check "corrupt prefix segment fails compaction"
         (contains e "frame checksum mismatch")
   | Ok () -> check "corrupt prefix segment fails compaction" false);
  check "failed compaction leaves file untouched"
    (file_bytes xpath = before);
  (* fragmentation bound: one-row append rounds add a
     segment each; within a bounded number of rounds
     a regrouping rebuild (no partial reuse) must
     occur, and partial reuse resumes after it *)
  let fpath = Filename.concat dir "frag.duck" in
  let fdb = build fpath in
  let partials = ref [] in
  for round = 0 to 15 do
    append_mid fdb (3000 + round) 1;
    die (D.save fdb fpath);
    die (D.compact fdb fpath);
    (match D.last_compaction_stats fdb with
     | Some s -> partials := s.D.cs_partial_reused_bytes :: !partials
     | None -> partials := 0 :: !partials)
  done;
  let partials = List.rev !partials in
  Printf.printf "frag partials %s\n%!"
    (String.concat "," (List.map string_of_int partials));
  check "append rounds mostly reuse prefix"
    (List.length (List.filter (fun p -> p > 500_000) partials)
     >= 8);
  check "fragmentation regroups within bound"
    (List.exists (fun p -> p = 0) partials);
  check "partial reuse resumes after regroup"
    (let rec go = function
       | 0 :: rest -> List.exists (fun p -> p > 500_000) rest
       | _ :: rest -> go rest
       | [] -> false
     in
     go partials);
  let fdb2 = die (D.load fpath) in
  check "fragmentation data intact"
    (List.length (die (D.select_all fdb2 "mid")) = 3016
     && lookup_ok fdb2 "mid" 3015 200
     && lookup_ok fdb2 "mid" 42 200);
  (* wide indexed table (average row over the packed
     bound, so index entries carry per-row checksums):
     prefix reuse must fill those checksums from the
     reused segment bytes *)
  let wpath = Filename.concat dir "wide.duck" in
  let wdb = D.open_db () in
  die (D.create_table wdb "wide" [ "id"; "body" ]);
  die (D.create_table wdb "small" [ "id"; "v" ]);
  die (D.create_index wdb "wide" "id");
  die (D.create_index wdb "small" "id");
  for i = 0 to 1499 do
    die
      (D.insert wdb "wide"
         [ D.Int (Int64.of_int i); D.Text (body "wide" i 2000) ])
  done;
  for i = 0 to 9 do
    die
      (D.insert wdb "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 200) ])
  done;
  die (D.save wdb wpath);
  for i = 1500 to 1504 do
    die
      (D.insert wdb "wide"
         [ D.Int (Int64.of_int i); D.Text (body "wide" i 2000) ])
  done;
  die (D.save wdb wpath);
  die (D.compact wdb wpath);
  check "wide append reuses prefix segments"
    (match stats wdb with
     | Some s ->
         s.D.cs_reused_tables = 1
         && s.D.cs_partial_reused_bytes > 2_500_000
     | None -> false);
  let wdb2 = die (D.load wpath) in
  check "wide rows lookup after prefix reuse"
    (lookup_ok wdb2 "wide" 42 2000
     && lookup_ok wdb2 "wide" 1499 2000
     && lookup_ok wdb2 "wide" 1504 2000
     && List.length (die (D.select_all wdb2 "wide")) = 1505);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
