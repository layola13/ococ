(* Phase 157: incremental compaction twenty-second
   substep -- the index merge no longer retains the
   whole old index payload.  Phase 143 splices an
   append-only table's index from its old frame and
   phase 149 streams the rebuilt payload out, but the
   merge itself still collected the verified old
   payload into one retained string: the header and
   directory, every block count, the decoded suffix
   entries and the copied blocks all read slices of
   it, so a tail append to a large table pinned the
   whole old index (entry-count sized) for the whole
   compaction.  The merge now reads only what it
   needs from the verified frame: header+directory
   exact-size, one u32 per block, the suffix blocks
   one at a time, and copied blocks streamed through
   a bounded buffer at emit.  Byte-identical output;
   any doubt still falls back to the canonical
   rebuild, and a corrupt old frame still fails the
   compaction before the rename.
   [cs_index_merge_old_streamed_bytes] reports the
   old payload bytes of successful merges.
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
  | Some s -> s
  | None -> failwith "no compaction stats"

let lookup_ok db table i len =
  match die (D.lookup_by db table "id" (D.Int (Int64.of_int i))) with
  | [ [ D.Int j; D.Text s ] ] ->
      j = Int64.of_int i && s = body table i len
  | _ -> false

(* big 30000 rows indexed on id (packed), small 10;
   the big index payload is entry-count sized *)
let build path =
  let db = D.open_db () in
  die (D.create_table db "big" [ "id"; "body" ]);
  die (D.create_table db "small" [ "id"; "v" ]);
  List.iter
    (fun t -> die (D.create_index db t "id"))
    [ "big"; "small" ];
  for i = 0 to 29999 do
    die
      (D.insert db "big"
         [ D.Int (Int64.of_int i); D.Text (body "big" i 200) ])
  done;
  for i = 0 to 9 do
    die
      (D.insert db "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 200) ])
  done;
  die (D.save db path);
  db

let append_big db first count =
  for i = first to first + count - 1 do
    die
      (D.insert db "big"
         [ D.Int (Int64.of_int i); D.Text (body "big" i 200) ])
  done

let corrupt_index path =
  let data = Bytes.of_string (file_bytes path) in
  let pat = "\000\000\000\003big\000\000\000\002id" in
  let m = String.length pat in
  let last = ref (-1) in
  for i = 0 to Bytes.length data - m do
    if Bytes.sub_string data i m = pat then last := i
  done;
  assert (!last >= 0);
  let at = !last + 40 in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 1));
  write_bytes path (Bytes.unsafe_to_string data)

let () =
  let dir = temp_dir "duck_phase157" in
  let path = Filename.concat dir "db.duck" in
  let db = build path in
  append_big db 30000 10;
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  die (D.compact db path);
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  let s = stats db in
  Printf.printf
    "compact alloc %.0f merged %d merge_old_streamed %d \
     rebuilt %d partial %d old_frame_streamed %d\n%!"
    alloc_delta s.D.cs_index_merged_bytes
    s.D.cs_index_merge_old_streamed_bytes s.D.cs_rebuilt_bytes
    s.D.cs_partial_reused_bytes s.D.cs_old_frame_streamed_bytes;
  check "tail append merges index blocks"
    (s.D.cs_index_merged_bytes > 100_000);
  check "old index payload streamed, not retained"
    (s.D.cs_index_merge_old_streamed_bytes
     > s.D.cs_index_merged_bytes);
  check "compact allocation bounded"
    (alloc_delta < 9_450_000.0);
  check "old and appended rows lookup"
    (lookup_ok db "big" 42 200 && lookup_ok db "big" 30009 200
     && lookup_ok db "small" 3 200);
  let db2 = die (D.load path) in
  check "reload after streamed merge"
    (List.length (die (D.select_all db2 "big")) = 30010
     && lookup_ok db2 "big" 0 200
     && lookup_ok db2 "big" 29999 200
     && lookup_ok db2 "big" 30009 200);
  (* second append round merges again *)
  append_big db 30010 10;
  die (D.save db path);
  die (D.compact db path);
  let s2 = stats db in
  check "second round merges streamed again"
    (s2.D.cs_index_merged_bytes > 100_000
     && s2.D.cs_index_merge_old_streamed_bytes
        > s2.D.cs_index_merged_bytes);
  check "second round data intact"
    (lookup_ok db "big" 30019 200);
  (* cold load append merges streamed, big stays lazy *)
  let cpath = Filename.concat dir "cold.duck" in
  ignore (build cpath);
  let cdb = die (D.load cpath) in
  append_big cdb 30000 10;
  die (D.save cdb cpath);
  die (D.compact cdb cpath);
  let sc = stats cdb in
  check "cold-load append merges streamed"
    (sc.D.cs_index_merged_bytes > 100_000
     && sc.D.cs_index_merge_old_streamed_bytes
        > sc.D.cs_index_merged_bytes);
  check "big stayed lazy through cold merge"
    (not (D.table_materialized cdb "big"));
  check "cold merge data intact"
    (lookup_ok cdb "big" 42 200 && lookup_ok cdb "big" 30009 200);
  (* interleaving append: fewer copied blocks, still
     streamed, equal keys keep insertion order *)
  let ipath = Filename.concat dir "inter.duck" in
  let idb = build ipath in
  die
    (D.insert idb "big"
       [ D.Int 15000L; D.Text (body "big" 15000 200) ]);
  die (D.compact idb ipath);
  let si = stats idb in
  check "interleaving append merges fewer blocks streamed"
    (si.D.cs_index_merged_bytes > 10_000
     && si.D.cs_index_merged_bytes < s.D.cs_index_merged_bytes
     && si.D.cs_index_merge_old_streamed_bytes
        > si.D.cs_index_merged_bytes);
  check "interleaving data intact"
    (match die (D.lookup_by idb "big" "id" (D.Int 15000L)) with
     | [ _; _ ] -> true
     | _ -> false);
  (* corrupt old index frame: compaction fails, file
     untouched *)
  let xpath = Filename.concat dir "corrupt.duck" in
  let xdb = build xpath in
  append_big xdb 30000 10;
  die (D.save xdb xpath);
  corrupt_index xpath;
  let before = file_bytes xpath in
  let xdb2 = die (D.load xpath) in
  append_big xdb2 30010 10;
  let result = D.compact xdb2 xpath in
  check "corrupt old index fails compaction"
    (match result with Error _ -> true | Ok () -> false);
  check "corrupt compaction leaves file untouched"
    (file_bytes xpath = before);
  (* no append: no merge, streamed zero *)
  let npath = Filename.concat dir "noop.duck" in
  let ndb = build npath in
  die (D.compact ndb npath);
  let sn = stats ndb in
  check "no-op compact merges nothing"
    (sn.D.cs_index_merged_bytes = 0
     && sn.D.cs_index_merge_old_streamed_bytes = 0);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
