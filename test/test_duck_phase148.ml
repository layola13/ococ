(* Phase 148: incremental compaction, thirteenth
   substep -- segment payloads streamed, never
   materialized whole.  Phases 145-147 streamed the
   directory in both directions, but every rebuilt
   segment frame was still built as one exact-size
   [Bytes] (up to the ~4 MiB segment cap) before being
   written, checksummed for its trailer, chunk-tabled
   (packed tables) and row-checksummed (unpacked
   indexed tables) out of that buffer.  A segment's
   consumers are all sequential -- the frame trailer
   is the phase-146 incremental lane64 over the
   payload, the packed chunk table is one lane64 per
   256-byte slice in order, a row checksum is the
   lane64 of that row's bytes -- so the payload is
   now emitted row by row through a bounded staging
   buffer: small pieces (row lengths, cell headers)
   accumulate in the staging buffer, text bodies pass
   through it in slices, and each flush feeds the
   trailer, the chunk table and any row checksum the
   flushed range completes or crosses.  No
   segment-sized string is materialized; the final
   file is byte-identical, reused and prefix segment
   frames are untouched, and index payloads are
   still built whole (their directory precedes the
   blocks it checksums).  [last_compaction_stats]
   reports the rebuilt segment payload bytes as
   [cs_segment_streamed_bytes] (0 on a no-op
   compaction, where every segment is reused).  No
   format change (DUCKDB7).  Synthetic data only;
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
         directory_old_streamed %d segment_streamed %d\n%!"
        s.D.cs_reused_bytes s.D.cs_rebuilt_bytes
        s.D.cs_dead_bytes s.D.cs_kernel_copied_bytes
        s.D.cs_partial_reused_bytes
        s.D.cs_index_merged_bytes
        s.D.cs_directory_old_streamed_bytes
        s.D.cs_segment_streamed_bytes;
      Some s
  | None -> None

let seg_streamed db =
  match D.last_compaction_stats db with
  | Some s -> s.D.cs_segment_streamed_bytes
  | None -> -1

(* exact compact-encoding sizes, mirroring the segment
   payload shape: 'S' + u32be row count, then per row a
   uvarint row length + the compact cells *)
let int_size v =
  let rec go n =
    if n >= 8 then 9
    else
      let bound = Int64.shift_left 1L (8 * n - 1) in
      if v >= Int64.neg bound && v < bound then 1 + n
      else go (n + 1)
  in
  go 1

let uvarint_len v =
  let rec go v n = if v < 128 then n else go (v lsr 7) (n + 1) in
  go v 1

let text_size len =
  if len <= 239 then 1 + len else 1 + uvarint_len len + len

let cell_size = function
  | D.Null -> 1
  | D.Int v -> int_size v
  | D.Text s -> text_size (String.length s)

let rows_payload rows =
  5
  + List.fold_left
      (fun acc row ->
        let size =
          List.fold_left (fun a c -> a + cell_size c) 0 row
        in
        acc + uvarint_len size + size)
      0 rows

(* [n] body rows [first .. first+n-1] of text length
   [len], split into canonical segments of at most
   1024 rows (every fixture table stays under the
   ~4 MiB segment byte cap within 1024 rows) *)
let body_table_payload first n len =
  let segments = (n + 1023) / 1024 in
  let rows =
    List.init n (fun k ->
        let i = first + k in
        [ D.Int (Int64.of_int i); D.Text (body "t" i len) ])
  in
  rows_payload rows + (5 * (segments - 1))

let edge_text_len i = (i * 37) mod 500

let edge_row i =
  [ D.Int (Int64.of_int i);
    D.Text (body "edge" i (edge_text_len i));
    (match i mod 4 with
     | 0 -> D.Null
     | 1 -> D.Int Int64.max_int
     | 2 -> D.Int Int64.min_int
     | _ -> D.Text (body "w" i 300)) ]

let edge_payload =
  rows_payload (List.init 200 edge_row)

(* big 8000 rows, mid 3000, plain 2000 (unindexed),
   small 10 (unpacked indexed: per-row checksums),
   huge 3 x 100000 (rows far past any staging buffer),
   edge 200 (text lengths sweeping the compact
   encoding boundaries); big/mid/small/huge/edge
   indexed on id *)
let build () =
  let db = D.open_db () in
  die (D.create_table db "big" [ "id"; "body" ]);
  die (D.create_table db "mid" [ "id"; "body" ]);
  die (D.create_table db "plain" [ "id"; "body" ]);
  die (D.create_table db "small" [ "id"; "v" ]);
  die (D.create_table db "huge" [ "id"; "v" ]);
  die (D.create_table db "edge" [ "id"; "v"; "w" ]);
  List.iter
    (fun t -> die (D.create_index db t "id"))
    [ "big"; "mid"; "small"; "huge"; "edge" ];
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
  for i = 0 to 2 do
    die
      (D.insert db "huge"
         [ D.Int (Int64.of_int i);
           D.Text (body "huge" i 100_000) ])
  done;
  for i = 0 to 199 do die (D.insert db "edge" (edge_row i)) done;
  db

let total_payload big_n mid_n small_n =
  body_table_payload 0 big_n 400
  + body_table_payload 0 mid_n 200
  + body_table_payload 0 2000 200
  + body_table_payload 0 small_n 2000
  + body_table_payload 0 3 100_000
  + edge_payload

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

let () =
  let dir = temp_dir "duck_phase148" in
  let path = Filename.concat dir "segstream.duck" in
  let db0 = build () in
  let expect_total = total_payload 8000 3000 10 in
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  die (D.save db0 path);
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf
    "first save segment payload %d bytes, file %d bytes, \
     allocated %.0f bytes\n%!"
    expect_total
    (String.length (file_bytes path))
    alloc_delta;
  check "first save streams every segment payload"
    (seg_streamed db0 = expect_total && expect_total > 4_000_000);
  ignore alloc_delta;
  check "first save directory still streams"
    (match D.last_compaction_stats db0 with
     | Some s -> s.D.cs_directory_streamed_bytes > 100_000
     | None -> false);
  (* append one row to the small table: its prefix
     segment is reused, only the appended row's
     segment is streamed, the rest are reused *)
  let db = die (D.load path) in
  append_rows db "small" 10 1 2000;
  die (D.save db path);
  die (D.compact db path);
  check "small touch streams only the appended segment"
    (match stats db with
     | Some s ->
         s.D.cs_segment_streamed_bytes
         = body_table_payload 10 1 2000
         && s.D.cs_kernel_copied_bytes > 0
         && s.D.cs_directory_old_streamed_bytes > 100_000
     | None -> false);
  check "rows intact after streamed segment"
    (lookup_ok db "big" 42 400 && lookup_ok db "mid" 42 200
     && lookup_ok db "small" 10 2000
     && lookup_ok db "huge" 2 100_000);
  (* no-op compaction: every segment reused, nothing
     streamed *)
  die (D.compact db path);
  check "no-op compaction streams no segment"
    (seg_streamed db = 0 && lookup_ok db "big" 7999 400);
  (* append to mid: prefix segments reused, only the
     appended rows' segment streamed, index merged *)
  append_rows db "mid" 3000 10 200;
  die (D.save db path);
  die (D.compact db path);
  check "mid append streams only the appended segment"
    (match stats db with
     | Some s ->
         s.D.cs_segment_streamed_bytes
         = body_table_payload 3000 10 200
         && s.D.cs_partial_reused_bytes > 500_000
         && s.D.cs_index_merged_bytes > 0
     | None -> false);
  (* append 2000 rows to big: prefix segments reused,
     only the two appended segments streamed, index
     merged; the allocation delta no longer carries
     the ~840 KB of appended segment payloads *)
  append_rows db "big" 8000 2000 400;
  die (D.save db path);
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  die (D.compact db path);
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf "big append compaction allocated %.0f bytes\n%!"
    alloc_delta;
  check "big append streams appended segments, allocs bounded"
    (match stats db with
     | Some s ->
         s.D.cs_segment_streamed_bytes
         = body_table_payload 8000 2000 400
         && s.D.cs_index_merged_bytes > 0
         && alloc_delta < 3_000_000.0
         && lookup_ok db "big" 9999 400
     | None -> false);
  (* non-append change to small (delete + insert) *)
  ignore
    (D.delete_where db "small" (function
      | [ D.Int 10L; _ ] -> true
      | _ -> false));
  append_rows db "small" 11 1 2000;
  die (D.save db path);
  die (D.compact db path);
  check "small rewrite streams its segment"
    (seg_streamed db = body_table_payload 0 11 2000
     && lookup_ok db "small" 11 2000);
  (* reload: counts, lookups across packed / unpacked /
     huge / edge shapes, edge rows byte-exact *)
  let db2 = die (D.load path) in
  check "reload after streamed-segment compactions"
    (List.length (die (D.select_all db2 "big")) = 10000
     && List.length (die (D.select_all db2 "mid")) = 3010
     && List.length (die (D.select_all db2 "plain")) = 2000
     && List.length (die (D.select_all db2 "small")) = 11
     && List.length (die (D.select_all db2 "huge")) = 3
     && die (D.select_all db2 "edge")
        = List.init 200 edge_row
     && lookup_ok db2 "big" 9999 400
     && lookup_ok db2 "mid" 3009 200
     && lookup_ok db2 "huge" 0 100_000
     && lookup_ok db2 "huge" 2 100_000);
  (* corrupt one byte inside the directory chunk
     tables: preserving refused, full rewrite streams
     every segment again, data survives *)
  append_rows db2 "small" 12 1 2000;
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
     && lookup_ok db2 "small" 12 2000
     && lookup_ok db2 "huge" 1 100_000);
  let db3 = die (D.load path) in
  check "reload after corrupt-directory refusal+restore"
    (List.length (die (D.select_all db3 "mid")) = 3010
     && die (D.select_all db3 "edge")
        = List.init 200 edge_row
     && lookup_ok db3 "small" 12 2000);
  (* tiny table: exact payload streamed on first save,
     nothing on the no-op compaction *)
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
  let tiny_streamed = seg_streamed tdb in
  die (D.compact tdb tpath);
  let tdb2 = die (D.load tpath) in
  check "tiny segment streams exact payload, then none"
    (tiny_streamed = body_table_payload 0 5 50
     && seg_streamed tdb = 0
     && List.length (die (D.select_all tdb2 "t")) = 5);
  (* empty db: no segments at all *)
  let epath = Filename.concat dir "empty.duck" in
  let edb = D.open_db () in
  die (D.save edb epath);
  die (D.compact edb epath);
  check "empty db streams no segment" (seg_streamed edb = 0);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
