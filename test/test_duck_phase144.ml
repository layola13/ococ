(* Phase 144: incremental compaction, ninth substep --
   append-only lazy tables compact without
   materializing.  Phase 142 reuses the prefix segment
   frames of an append-only table and phase 143 merges
   its indexes, but the snapshot plan still materialized
   the whole table first: a cold process appending new
   messages to the largest table paid its full row heap
   on every journal compaction, exactly the RSS the
   lazy load exists to avoid.  This phase builds the
   plan for a still-lazy insert-only-overlay table from
   the overlay rows alone (prefix segments carried,
   appended rows grouped as before, indexes merged from
   the old frames), and the table stays lazy over the
   new snapshot.  Any doubt -- packed decision not
   pinned by the segment lengths, fragmentation past
   the bound, an index that cannot merge -- falls back
   to materializing exactly as before.
   [last_compaction_stats] reports the count as
   [cs_lazy_append_tables].  No format change
   (DUCKDB7).  Synthetic data only; never touches a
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

let stats db =
  match D.last_compaction_stats db with
  | Some s ->
      Printf.printf
        "compaction stats reused_tables %d reused %d rebuilt %d \
         dead %d kernel_copied %d verify_skipped %d \
         hole_punched %d partial %d index_merged %d \
         lazy_append %d\n%!"
        s.D.cs_reused_tables s.D.cs_reused_bytes
        s.D.cs_rebuilt_bytes s.D.cs_dead_bytes
        s.D.cs_kernel_copied_bytes
        s.D.cs_verify_skipped_bytes
        s.D.cs_hole_punched_bytes
        s.D.cs_partial_reused_bytes
        s.D.cs_index_merged_bytes s.D.cs_lazy_append_tables;
      Some s
  | None -> None

let lazy_tables db =
  match D.last_compaction_stats db with
  | Some s -> s.D.cs_lazy_append_tables
  | None -> -1

(* big 8000 rows, mid 3000, plain 2000 (unindexed),
   small 10; big/mid/small indexed on id, packed rows *)
let build path =
  let db = D.open_db () in
  die (D.create_table db "big" [ "id"; "body" ]);
  die (D.create_table db "mid" [ "id"; "body" ]);
  die (D.create_table db "plain" [ "id"; "body" ]);
  die (D.create_table db "small" [ "id"; "v" ]);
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
  for i = 0 to 1999 do
    die
      (D.insert db "plain"
         [ D.Int (Int64.of_int i); D.Text (body "plain" i 200) ])
  done;
  for i = 0 to 9 do
    die
      (D.insert db "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 2000) ])
  done;
  die (D.save db path);
  db

let append_rows db table first count len =
  for i = first to first + count - 1 do
    die
      (D.insert db table
         [ D.Int (Int64.of_int i); D.Text (body table i len) ])
  done

let lookup_ok db table i len =
  match die (D.lookup_by db table "id" (D.Int (Int64.of_int i))) with
  | [ [ D.Int j; D.Text s ] ] ->
      j = Int64.of_int i && s = body table i len
  | _ -> false

(* flip one byte inside the last occurrence of the
   mid.id index header pattern, as in phase 143 *)
let corrupt_index path =
  let data = Bytes.of_string (file_bytes path) in
  let pat = "\000\000\000\003mid\000\000\000\002id" in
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

(* flip one byte inside a mid segment body *)
let corrupt_segment path =
  let data = Bytes.of_string (file_bytes path) in
  let pat = body "mid" 42 200 in
  let m = String.length pat in
  let at = ref (-1) in
  for i = 0 to Bytes.length data - m do
    if !at < 0 && Bytes.sub_string data i m = pat then at := i
  done;
  assert (!at >= 0);
  let at = !at + 100 in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 1));
  write_bytes path (Bytes.unsafe_to_string data)

let () =
  let dir = temp_dir "duck_phase144" in
  (* cold append to the largest table: compaction must
     not materialize it (or any other table), and the
     heap must not grow by its rows *)
  let path = Filename.concat dir "cold.duck" in
  ignore (build path);
  let db = die (D.load path) in
  append_rows db "big" 8000 10 400;
  die (D.save db path);
  Gc.full_major ();
  let heap_before = (Gc.stat ()).Gc.heap_words in
  die (D.compact db path);
  Gc.full_major ();
  let heap_after = (Gc.stat ()).Gc.heap_words in
  Printf.printf "heap words before compact %d after %d\n%!"
    heap_before heap_after;
  check "cold append compacts without materializing"
    (match stats db with
     | Some s ->
         s.D.cs_lazy_append_tables = 1
         && s.D.cs_partial_reused_bytes > 3_000_000
         && s.D.cs_index_merged_bytes > 50_000
     | None -> false);
  check "big and mid stayed lazy"
    (not (D.table_materialized db "big")
     && not (D.table_materialized db "mid"));
  check "compaction heap growth bounded"
    (heap_after - heap_before < 400_000);
  check "old and appended rows lookup while lazy"
    (lookup_ok db "big" 42 400 && lookup_ok db "big" 8009 400
     && lookup_ok db "mid" 42 200);
  (* second append round on the same db value: the
     table is lazy over the new snapshot now *)
  append_rows db "big" 8010 10 400;
  die (D.save db path);
  die (D.compact db path);
  check "second cold round stays lazy"
    (lazy_tables db = 1
     && not (D.table_materialized db "big")
     && lookup_ok db "big" 8019 400);
  let db2 = die (D.load path) in
  check "reload after lazy compaction"
    (List.length (die (D.select_all db2 "big")) = 8020
     && lookup_ok db2 "big" 0 400
     && lookup_ok db2 "big" 7999 400
     && lookup_ok db2 "big" 8019 400
     && List.length (die (D.select_all db2 "mid")) = 3000);
  (* journal replay form: appends saved as journal,
     replayed into the overlay on load, then compacted *)
  let rpath = Filename.concat dir "replay.duck" in
  ignore (build rpath);
  let rdb = die (D.load rpath) in
  append_rows rdb "mid" 3000 10 200;
  die (D.save rdb rpath);
  let rdb2 = die (D.load rpath) in
  die (D.compact rdb2 rpath);
  check "replay append compacts without materializing"
    (lazy_tables rdb2 = 1
     && not (D.table_materialized rdb2 "mid")
     && lookup_ok rdb2 "mid" 3009 200);
  (* unindexed append-only table: no index to merge *)
  let ppath = Filename.concat dir "plain.duck" in
  ignore (build ppath);
  let pdb = die (D.load ppath) in
  append_rows pdb "plain" 2000 10 200;
  die (D.save pdb ppath);
  die (D.compact pdb ppath);
  check "unindexed cold append stays lazy"
    (match stats pdb with
     | Some s ->
         s.D.cs_lazy_append_tables = 1
         && s.D.cs_partial_reused_bytes > 300_000
         && s.D.cs_index_merged_bytes = 0
     | None -> false);
  let pdb2 = die (D.load ppath) in
  check "unindexed data intact"
    (List.length (die (D.select_all pdb2 "plain")) = 2010);
  (* same-process materialized append: unchanged
     phase 142/143 path, nothing lazy claimed *)
  let mpath = Filename.concat dir "materialized.duck" in
  let mdb = build mpath in
  append_rows mdb "mid" 3000 10 200;
  die (D.save mdb mpath);
  die (D.compact mdb mpath);
  check "materialized append claims no lazy table"
    (match stats mdb with
     | Some s ->
         s.D.cs_lazy_append_tables = 0
         && s.D.cs_partial_reused_bytes > 500_000
         && s.D.cs_index_merged_bytes > 15_000
     | None -> false);
  (* prepend append: no index block can splice, so the
     compaction falls back to materializing, exactly
     the phase 143 canonical rebuild *)
  let bpath = Filename.concat dir "before.duck" in
  ignore (build bpath);
  let bdb = die (D.load bpath) in
  for i = -10 to -1 do
    die
      (D.insert bdb "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done;
  die (D.save bdb bpath);
  die (D.compact bdb bpath);
  check "prepend append falls back to materializing"
    (lazy_tables bdb = 0 && D.table_materialized bdb "mid");
  let bdb2 = die (D.load bpath) in
  check "prepend data intact"
    (lookup_ok bdb2 "mid" (-1) 200
     && lookup_ok bdb2 "mid" 0 200
     && List.length (die (D.select_all bdb2 "mid")) = 3010);
  (* interleaving append: merge splices the blocks
     before the insertion point, still lazy, equal keys
     keep insertion order *)
  let ipath = Filename.concat dir "interleave.duck" in
  ignore (build ipath);
  let idb = die (D.load ipath) in
  for i = 2000 to 2004 do
    die
      (D.insert idb "mid"
         [ D.Int (Int64.of_int i); D.Text (body "midb" i 200) ])
  done;
  die (D.save idb ipath);
  die (D.compact idb ipath);
  check "interleaving cold append stays lazy"
    (lazy_tables idb = 1
     && not (D.table_materialized idb "mid"));
  let idb2 = die (D.load ipath) in
  check "equal keys keep insertion order"
    (match die (D.lookup_by idb2 "mid" "id" (D.Int 2000L)) with
     | [ [ D.Int _; D.Text a ]; [ D.Int _; D.Text b ] ] ->
         a = body "mid" 2000 200 && b = body "midb" 2000 200
     | _ -> false);
  (* large append crossing several new blocks *)
  let lpath = Filename.concat dir "large.duck" in
  ignore (build lpath);
  let ldb = die (D.load lpath) in
  append_rows ldb "mid" 3000 2000 200;
  die (D.save ldb lpath);
  die (D.compact ldb lpath);
  check "large cold append stays lazy"
    (lazy_tables ldb = 1
     && not (D.table_materialized ldb "mid"));
  let ldb2 = die (D.load lpath) in
  check "large append data intact"
    (List.length (die (D.select_all ldb2 "mid")) = 5000
     && lookup_ok ldb2 "mid" 4999 200);
  (* wide unpacked table ('U' index with per-row
     checksums): appended checksums are recorded while
     writing, prefix checksums ride the merged index *)
  let wpath = Filename.concat dir "wide.duck" in
  let wdb0 = D.open_db () in
  die (D.create_table wdb0 "wide" [ "id"; "body" ]);
  die (D.create_table wdb0 "small" [ "id"; "v" ]);
  die (D.create_index wdb0 "wide" "id");
  die (D.create_index wdb0 "small" "id");
  for i = 0 to 1499 do
    die
      (D.insert wdb0 "wide"
         [ D.Int (Int64.of_int i); D.Text (body "wide" i 2000) ])
  done;
  for i = 0 to 9 do
    die
      (D.insert wdb0 "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 200) ])
  done;
  die (D.save wdb0 wpath);
  let wdb = die (D.load wpath) in
  append_rows wdb "wide" 1500 5 2000;
  die (D.save wdb wpath);
  die (D.compact wdb wpath);
  check "wide cold append stays lazy"
    (match stats wdb with
     | Some s ->
         s.D.cs_lazy_append_tables = 1
         && s.D.cs_partial_reused_bytes > 2_500_000
         && s.D.cs_index_merged_bytes > 10_000
     | None -> false);
  let wdb2 = die (D.load wpath) in
  check "wide rows lookup after lazy compaction"
    (lookup_ok wdb2 "wide" 42 2000
     && lookup_ok wdb2 "wide" 1499 2000
     && lookup_ok wdb2 "wide" 1504 2000
     && List.length (die (D.select_all wdb2 "wide")) = 1505);
  (* two indexes on the append-only table: both merge *)
  let tpath = Filename.concat dir "multi.duck" in
  let tdb0 = D.open_db () in
  die (D.create_table tdb0 "multi" [ "id"; "grp"; "body" ]);
  die (D.create_table tdb0 "small" [ "id"; "v" ]);
  die (D.create_index tdb0 "multi" "id");
  die (D.create_index tdb0 "multi" "grp");
  die (D.create_index tdb0 "small" "id");
  for i = 0 to 2999 do
    die
      (D.insert tdb0 "multi"
         [ D.Int (Int64.of_int i);
           D.Int (Int64.of_int (i mod 7));
           D.Text (body "multi" i 200) ])
  done;
  for i = 0 to 9 do
    die
      (D.insert tdb0 "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 2000) ])
  done;
  die (D.save tdb0 tpath);
  let tdb = die (D.load tpath) in
  for i = 3000 to 3009 do
    die
      (D.insert tdb "multi"
         [ D.Int (Int64.of_int i);
           D.Int 6L;
           D.Text (body "multi" i 200) ])
  done;
  die (D.save tdb tpath);
  die (D.compact tdb tpath);
  check "two-index cold append stays lazy"
    (lazy_tables tdb = 1
     && not (D.table_materialized tdb "multi"));
  let tdb2 = die (D.load tpath) in
  check "two-index data intact"
    (List.length (die (D.select_all tdb2 "multi")) = 3010
     && (match
           die (D.lookup_by tdb2 "multi" "grp" (D.Int 6L))
         with
         | rows -> List.length rows = 438));
  (* text keys, then an appended key over the packed
     entry bound: merge falls back and materializes *)
  let kpath = Filename.concat dir "textkey.duck" in
  let kdb0 = D.open_db () in
  die (D.create_table kdb0 "tk" [ "k"; "v" ]);
  die (D.create_table kdb0 "small" [ "id"; "v" ]);
  die (D.create_index kdb0 "tk" "k");
  die (D.create_index kdb0 "small" "id");
  for i = 0 to 1999 do
    die
      (D.insert kdb0 "tk"
         [ D.Text (Printf.sprintf "k%06d" i);
           D.Text (body "tk" i 600) ])
  done;
  for i = 0 to 9 do
    die
      (D.insert kdb0 "small"
         [ D.Int (Int64.of_int i); D.Text (body "small" i 2000) ])
  done;
  die (D.save kdb0 kpath);
  let kdb = die (D.load kpath) in
  for i = 2000 to 2009 do
    die
      (D.insert kdb "tk"
         [ D.Text (Printf.sprintf "k%06d" i);
           D.Text (body "tk" i 600) ])
  done;
  die (D.save kdb kpath);
  die (D.compact kdb kpath);
  check "text-key cold append stays lazy"
    (lazy_tables kdb = 1 && not (D.table_materialized kdb "tk"));
  let long_key = String.make 300 'z' in
  die (D.insert kdb "tk" [ D.Text long_key; D.Text (body "tk" 9999 600) ]);
  die (D.save kdb kpath);
  die (D.compact kdb kpath);
  check "packed-bound overflow falls back to materializing"
    (lazy_tables kdb = 0 && D.table_materialized kdb "tk");
  let kdb2 = die (D.load kpath) in
  check "text-key data intact after fallback"
    (match die (D.lookup_by kdb2 "tk" "k" (D.Text long_key)) with
     | [ [ D.Text k; D.Text _ ] ] -> k = long_key
     | _ -> false);
  (* repeated one-row append rounds: lazy while the
     segment count stays within the fragmentation
     bound, then a materializing regroup round.
     Phase 225: the bound is 2x canonical + 8 (was
     1x + 8), so regrouping takes more rounds. *)
  let fpath = Filename.concat dir "fragment.duck" in
  ignore (build fpath);
  let lazy_rounds = ref 0 in
  let regrouped = ref false in
  for round = 0 to 29 do
    let fdb = die (D.load fpath) in
    append_rows fdb "mid" (3000 + round) 1 200;
    die (D.save fdb fpath);
    die (D.compact fdb fpath);
    if lazy_tables fdb = 1 then incr lazy_rounds
    else if not !regrouped then
      regrouped := D.table_materialized fdb "mid"
  done;
  Printf.printf "fragment rounds lazy %d regrouped %b\n%!"
    !lazy_rounds !regrouped;
  check "fragmentation bound eventually regroups"
    (!lazy_rounds >= 4 && !regrouped);
  let fdb2 = die (D.load fpath) in
  check "fragment rounds data intact"
    (List.length (die (D.select_all fdb2 "mid")) = 3030
     && lookup_ok fdb2 "mid" 3029 200);
  (* corrupt prefix segment after cold append: the
     reused frame verification fails the compaction,
     file untouched, table still lazy with its overlay *)
  let xpath = Filename.concat dir "corrupt-seg.duck" in
  ignore (build xpath);
  let xdb = die (D.load xpath) in
  append_rows xdb "mid" 3000 10 200;
  die (D.save xdb xpath);
  corrupt_segment xpath;
  let before = file_bytes xpath in
  (match D.compact xdb xpath with
   | Error e ->
       check "corrupt prefix segment fails compaction"
         (contains e "frame checksum mismatch")
   | Ok () -> check "corrupt prefix segment fails compaction" false);
  check "failed compaction leaves file untouched"
    (file_bytes xpath = before);
  check "failed compaction keeps table lazy"
    (not (D.table_materialized xdb "mid"));
  (* corrupt old index after cold append: same
     phase 143 failure, file untouched *)
  let ypath = Filename.concat dir "corrupt-idx.duck" in
  ignore (build ypath);
  let ydb = die (D.load ypath) in
  append_rows ydb "mid" 3000 10 200;
  die (D.save ydb ypath);
  corrupt_index ypath;
  let before = file_bytes ypath in
  (match D.compact ydb ypath with
   | Error e ->
       check "corrupt old index fails compaction"
         (contains e "frame checksum mismatch")
   | Ok () -> check "corrupt old index fails compaction" false);
  check "index failure leaves file untouched"
    (file_bytes ypath = before);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
