(* Phase 149: incremental compaction, fourteenth
   substep -- index payloads streamed, never
   materialized whole.  Phase 148 streamed segment
   payloads, but every rebuilt index frame was still
   built as one exact-size [Bytes] ('P'/'U' compact,
   phase 43) or as per-block [Buffer]s copied into
   one payload string ('V'/'W' wide), and a merged
   append-only index (phase 143) spliced its copied
   blocks into a fresh whole payload too.  The index
   directory precedes the blocks it checksums, so
   the payload cannot be emitted in one naive pass;
   but entry lengths are already exact before any
   encoding, so each block is encoded twice through
   a bounded staging buffer -- once feeding only its
   lane64 for the directory, once emitting -- and
   the header, MD5 and directory (small next to the
   blocks) go out between the passes.  Copied merge
   blocks emit as slices of the verified old payload
   the merge already holds.  No index-sized string
   is materialized; the final file is byte-identical
   and reused index frames are untouched.
   [last_compaction_stats] reports the rebuilt index
   payload bytes as [cs_index_streamed_bytes] (0 on
   a no-op compaction, where every index is reused).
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
  | Some s ->
      Printf.printf
        "compaction stats reused %d rebuilt %d dead %d \
         kernel_copied %d partial %d index_merged %d \
         segment_streamed %d index_streamed %d\n%!"
        s.D.cs_reused_bytes s.D.cs_rebuilt_bytes
        s.D.cs_dead_bytes s.D.cs_kernel_copied_bytes
        s.D.cs_partial_reused_bytes
        s.D.cs_index_merged_bytes
        s.D.cs_segment_streamed_bytes
        s.D.cs_index_streamed_bytes;
      Some s
  | None -> None

let idx_streamed db =
  match D.last_compaction_stats db with
  | Some s -> s.D.cs_index_streamed_bytes
  | None -> -1

(* big 8000 rows inserted descending (packed 'P'
   index, sort path), mid 3000 (packed 'P'), small
   10 x 2000 (unpacked 'U'), wide 300 rows with a
   300-byte text key and 300-byte text metadata
   (entry past the 'P' u8 bound and the 'U'/'V' u16
   block bound, so 'W'), dup 600 rows over 200
   duplicate keys (packed 'P'); all indexed *)
let build () =
  let db = D.open_db () in
  die (D.create_table db "big" [ "id"; "body" ]);
  die (D.create_table db "mid" [ "id"; "body" ]);
  die (D.create_table db "small" [ "id"; "v" ]);
  die (D.create_table db "wide" [ "k"; "v" ]);
  die (D.create_table db "dup" [ "id"; "v" ]);
  List.iter
    (fun t -> die (D.create_index db t "id"))
    [ "big"; "mid"; "small"; "dup" ];
  die (D.create_index db "wide" "k");
  for i = 7999 downto 0 do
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
  for i = 0 to 299 do
    die
      (D.insert db "wide"
         [ D.Text (body "widekey" i 300);
           D.Text (body "wideval" i 300) ])
  done;
  for i = 0 to 599 do
    die
      (D.insert db "dup"
         [ D.Int (Int64.of_int (i / 3));
           D.Text (body "dup" i 50) ])
  done;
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

let wide_lookup_ok db i =
  match
    die
      (D.lookup_by db "wide" "k" (D.Text (body "widekey" i 300)))
  with
  | [ [ D.Text k; D.Text v ] ] ->
      k = body "widekey" i 300 && v = body "wideval" i 300
  | _ -> false

let () =
  let dir = temp_dir "duck_phase149" in
  let path = Filename.concat dir "idxstream.duck" in
  let db0 = build () in
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  die (D.save db0 path);
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf
    "first save file %d bytes, allocated %.0f bytes, \
     index_streamed %d\n%!"
    (String.length (file_bytes path))
    alloc_delta (idx_streamed db0);
  check "first save streams every index payload"
    (idx_streamed db0 > 200_000);
  ignore alloc_delta;
  check "first save segment streaming still on"
    (match D.last_compaction_stats db0 with
     | Some s -> s.D.cs_segment_streamed_bytes > 3_000_000
     | None -> false);
  (* append one row to the small table: only its
     'U' index is rebuilt (streamed); the packed and
     wide indexes are reused whole *)
  let db = die (D.load path) in
  append_rows db "small" 10 1 2000;
  die (D.save db path);
  die (D.compact db path);
  check "small touch streams only the small index"
    (match stats db with
     | Some s ->
         s.D.cs_index_streamed_bytes > 0
         && s.D.cs_index_streamed_bytes < 5_000
         && s.D.cs_kernel_copied_bytes > 0
     | None -> false);
  check "rows intact after streamed index"
    (lookup_ok db "big" 42 400 && lookup_ok db "mid" 42 200
     && lookup_ok db "small" 10 2000 && wide_lookup_ok db 7);
  (* no-op compaction: every index reused, nothing
     streamed *)
  die (D.compact db path);
  check "no-op compaction streams no index"
    (idx_streamed db = 0 && lookup_ok db "big" 7999 400);
  (* append to mid: prefix segments reused, the index
     merges from the old frame and the merged payload
     streams (copied blocks as old-payload slices) *)
  append_rows db "mid" 3000 10 200;
  die (D.save db path);
  die (D.compact db path);
  check "mid append streams the merged index"
    (match stats db with
     | Some s ->
         s.D.cs_index_streamed_bytes > 25_000
         && s.D.cs_index_merged_bytes > 0
         && s.D.cs_partial_reused_bytes > 500_000
     | None -> false);
  (* append 2000 rows to big: merged index streams;
     the allocation delta no longer carries the
     ~100 KB index payload build *)
  append_rows db "big" 8000 2000 400;
  die (D.save db path);
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  die (D.compact db path);
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf "big append compaction allocated %.0f bytes\n%!"
    alloc_delta;
  check "big append streams merged index, allocs bounded"
    (match stats db with
     | Some s ->
         s.D.cs_index_streamed_bytes > 100_000
         && s.D.cs_index_merged_bytes > 0
         && alloc_delta < 3_000_000.0
         && lookup_ok db "big" 9999 400
     | None -> false);
  (* non-append change to wide (delete + insert): the
     'W' index rebuilds canonical and streams *)
  ignore
    (D.delete_where db "wide" (function
      | [ D.Text k; _ ] -> k = body "widekey" 0 300
      | _ -> false));
  die
    (D.insert db "wide"
       [ D.Text (body "widekey" 300 300);
         D.Text (body "wideval" 300 300) ]);
  die (D.save db path);
  die (D.compact db path);
  check "wide rewrite streams its W index"
    (idx_streamed db > 90_000 && wide_lookup_ok db 300
     && wide_lookup_ok db 299);
  (* reload: counts, lookups across packed / unpacked /
     wide / duplicate shapes *)
  let db2 = die (D.load path) in
  check "reload after streamed-index compactions"
    (List.length (die (D.select_all db2 "big")) = 10000
     && List.length (die (D.select_all db2 "mid")) = 3010
     && List.length (die (D.select_all db2 "small")) = 11
     && List.length (die (D.select_all db2 "wide")) = 300
     && List.length
          (die (D.lookup_by db2 "dup" "id" (D.Int 42L)))
        = 3
     && lookup_ok db2 "big" 0 400
     && lookup_ok db2 "big" 9999 400
     && lookup_ok db2 "mid" 3009 200
     && wide_lookup_ok db2 150);
  (* corrupt one byte inside the directory chunk
     tables: preserving refused, full rewrite streams
     every index again, data survives *)
  append_rows db2 "small" 11 1 2000;
  die (D.save db2 path);
  let orig = file_bytes path in
  let data = Bytes.of_string orig in
  let at = 25 + 5000 in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 1));
  write_bytes path (Bytes.unsafe_to_string data);
  (* phase 285: external same-size flip refused
     replaced-under-us, file untouched; restore the
     acked bytes and the same db value compacts *)
  let refused =
    match D.compact db2 path with
    | Error e ->
        let n = String.length e in
        let rec has i =
          i + 17 <= n
          && (String.sub e i 17 = "replaced under us"
              || has (i + 1))
        in
        has 0
    | Ok () -> false
  in
  let untouched = file_bytes path = Bytes.unsafe_to_string data in
  write_bytes path orig;
  die (D.compact db2 path);
  check "corrupt directory refused replaced-under-us, restore lands"
    (refused && untouched
     && lookup_ok db2 "big" 42 400
     && lookup_ok db2 "small" 11 2000
     && wide_lookup_ok db2 3);
  let db3 = die (D.load path) in
  check "reload after corrupt-directory refusal+restore"
    (List.length (die (D.select_all db3 "mid")) = 3010
     && lookup_ok db3 "small" 11 2000
     && wide_lookup_ok db3 300);
  (* tiny table: exact 'P' payload streamed on first
     save (header 32 + MD5 16 + directory 20 + one
     block 35), nothing on the no-op compaction *)
  let tpath = Filename.concat dir "tiny.duck" in
  let tdb = D.open_db () in
  die (D.create_table tdb "t" [ "id"; "v" ]);
  die (D.create_index tdb "t" "id");
  for i = 0 to 4 do
    die
      (D.insert tdb "t"
         [ D.Int (Int64.of_int i); D.Text (body "tiny" i 50) ])
  done;
  die (D.save tdb tpath);
  let tiny_streamed = idx_streamed tdb in
  Printf.printf "tiny index_streamed %d\n%!" tiny_streamed;
  die (D.compact tdb tpath);
  let tdb2 = die (D.load tpath) in
  check "tiny index streams exact payload, then none"
    (tiny_streamed = 103 && idx_streamed tdb = 0
     && List.length (die (D.select_all tdb2 "t")) = 5);
  (* empty indexed table: header + MD5 only *)
  let epath = Filename.concat dir "emptyidx.duck" in
  let edb = D.open_db () in
  die (D.create_table edb "t" [ "id"; "v" ]);
  die (D.create_index edb "t" "id");
  die (D.save edb epath);
  let empty_streamed = idx_streamed edb in
  die (D.compact edb epath);
  check "empty index streams header only, then none"
    (empty_streamed = 48 && idx_streamed edb = 0);
  (* empty db: no indexes at all *)
  let npath = Filename.concat dir "empty.duck" in
  let ndb = D.open_db () in
  die (D.save ndb npath);
  die (D.compact ndb npath);
  check "empty db streams no index" (idx_streamed ndb = 0);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
