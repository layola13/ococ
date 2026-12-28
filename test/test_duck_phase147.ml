(* Phase 147: incremental compaction, twelfth substep --
   the old directory frame streamed, never retained.
   Phase 146 streamed the new directory payload, but its
   honest bound remained: the reuse check still read the
   whole old directory frame into one string, copied the
   payload out of it with [String.sub] to parse the index
   entries, and retained the frame for the whole
   compaction so a kernel-copied preserving rewrite could
   diff the new pieces against it -- two directory-sized
   allocations (measured on this fixture: about 244,000 of
   the 274,168 bytes a no-op compaction allocated in
   phase 146) plus a directory-sized retention.  The old
   frame is now verified by streaming it through a bounded
   buffer into the incremental lane64, its index entries
   are parsed by a second bounded-buffer pass that seeks
   over the chunk tables, and the phase-145 patch diff
   compares the new pieces against bounded-buffer refills
   from the base file instead of a retained string.  The
   final file is byte-identical, a corrupt directory is
   still refused by the reuse check and falls back to the
   full rewrite, and an unparseable directory still only
   loses the index-merge entries, exactly as before.
   [last_compaction_stats] reports the accepted old frame
   length as [cs_directory_old_streamed_bytes] (0 when no
   reuse context was accepted).  No format change
   (DUCKDB7).  Synthetic data only; never touches a real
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
         lazy_append %d directory_skipped %d \
         directory_streamed %d directory_old_streamed %d\n%!"
        s.D.cs_reused_tables s.D.cs_reused_bytes
        s.D.cs_rebuilt_bytes s.D.cs_dead_bytes
        s.D.cs_kernel_copied_bytes
        s.D.cs_verify_skipped_bytes
        s.D.cs_hole_punched_bytes
        s.D.cs_partial_reused_bytes
        s.D.cs_index_merged_bytes s.D.cs_lazy_append_tables
        s.D.cs_directory_skipped_bytes
        s.D.cs_directory_streamed_bytes
        s.D.cs_directory_old_streamed_bytes;
      Some s
  | None -> None

let old_streamed db =
  match D.last_compaction_stats db with
  | Some s -> s.D.cs_directory_old_streamed_bytes
  | None -> -1

let dir_skipped db =
  match D.last_compaction_stats db with
  | Some s -> s.D.cs_directory_skipped_bytes
  | None -> -1

(* directory frame: magic 8 + header frame 4+5+8, then
   u32be payload length *)
let dir_payload_len path =
  let data = file_bytes path in
  (Char.code data.[25] lsl 24)
  lor (Char.code data.[26] lsl 16)
  lor (Char.code data.[27] lsl 8)
  lor Char.code data.[28]

let dir_frame_len path = 4 + dir_payload_len path + 8

let dir_frame_bytes path =
  let data = file_bytes path in
  String.sub data 25 (dir_frame_len path)

(* big 8000 rows, mid 3000, plain 2000 (unindexed),
   small 10; big/mid/small indexed on id, packed rows
   for big/mid so the directory carries their chunk
   tables *)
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

let () =
  let dir = temp_dir "duck_phase147" in
  let path = Filename.concat dir "oldstream.duck" in
  let db0 = build path in
  Printf.printf "directory payload %d bytes, file %d bytes\n%!"
    (dir_payload_len path)
    (String.length (file_bytes path));
  check "first save has no old directory to stream"
    (old_streamed db0 = 0 && dir_payload_len path > 100_000);
  (* touch only the small table: the reuse check streams
     the old frame (verify + index-entry parse) and the
     preserving rewrite diffs against bounded refills,
     still patching exactly as phase 145 *)
  let frame_before = dir_frame_len path in
  let db = die (D.load path) in
  append_rows db "small" 10 1 2000;
  die (D.save db path);
  die (D.compact db path);
  check "small touch streams old frame and patches"
    (match stats db with
     | Some s ->
         s.D.cs_directory_old_streamed_bytes = frame_before
         && s.D.cs_directory_skipped_bytes > 100_000
         && s.D.cs_kernel_copied_bytes > 0
     | None -> false);
  check "rows intact after streamed old frame"
    (lookup_ok db "big" 42 400 && lookup_ok db "mid" 42 200
     && lookup_ok db "small" 10 2000);
  (* no-op compaction: the whole old frame is skipped in
     the file, and the allocation delta no longer carries
     the frame string plus its payload copy (about
     244,000 bytes on this fixture in phase 146) *)
  let frame_len = dir_frame_len path in
  let frame_bytes = dir_frame_bytes path in
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  die (D.compact db path);
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf "no-op compaction allocated %.0f bytes\n%!"
    alloc_delta;
  check "no-op streams old frame, skips it whole, allocs bounded"
    (old_streamed db = frame_len
     && dir_skipped db = frame_len
     && dir_frame_bytes path = frame_bytes
     && alloc_delta < 160_000.0);
  (* append to mid: the index merge needs the old index
     frame entry, which now comes from the streamed
     directory parse *)
  let frame_before = dir_frame_len path in
  append_rows db "mid" 3000 10 200;
  die (D.save db path);
  die (D.compact db path);
  check "mid append streams old frame, merge entries parsed"
    (match stats db with
     | Some s ->
         s.D.cs_directory_old_streamed_bytes = frame_before
         && s.D.cs_directory_skipped_bytes > 100_000
         && s.D.cs_partial_reused_bytes > 500_000
         && s.D.cs_index_merged_bytes > 0
     | None -> false);
  (* large append: the directory grows into the slack;
     the diff streams the shorter old frame and writes
     the growth tail *)
  let frame_before = dir_frame_len path in
  append_rows db "mid" 3010 2000 200;
  die (D.save db path);
  die (D.compact db path);
  check "directory growth streams old frame, patches prefix"
    (match stats db with
     | Some s ->
         dir_frame_len path > frame_before + 10_000
         && s.D.cs_directory_old_streamed_bytes = frame_before
         && s.D.cs_directory_skipped_bytes > 100_000
     | None -> false);
  let db2 = die (D.load path) in
  check "reload after streamed-old-frame compactions"
    (List.length (die (D.select_all db2 "big")) = 8000
     && List.length (die (D.select_all db2 "mid")) = 5010
     && List.length (die (D.select_all db2 "plain")) = 2000
     && List.length (die (D.select_all db2 "small")) = 11
     && lookup_ok db2 "big" 7999 400
     && lookup_ok db2 "mid" 5009 200
     && lookup_ok db2 "small" 10 2000);
  (* non-append change to small (delete + insert) *)
  let frame_before = dir_frame_len path in
  ignore
    (D.delete_where db2 "small" (function
      | [ D.Int 10L; _ ] -> true
      | _ -> false));
  append_rows db2 "small" 11 1 2000;
  die (D.save db2 path);
  die (D.compact db2 path);
  check "small rewrite streams old frame"
    (old_streamed db2 = frame_before
     && dir_skipped db2 > 100_000
     && lookup_ok db2 "small" 11 2000
     && lookup_ok db2 "big" 42 400);
  (* corrupt one byte inside the directory chunk tables:
     the streamed verify refuses the preserving layout,
     compaction falls back to the full rewrite, no old
     frame is reported streamed, and the data survives *)
  let db3 = die (D.load path) in
  append_rows db3 "small" 12 1 2000;
  die (D.save db3 path);
  let orig = file_bytes path in
  let data = Bytes.of_string orig in
  let at = 25 + 5000 in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 1));
  write_bytes path (Bytes.unsafe_to_string data);
  (* phase 285: an external same-size flip is refused
     replaced-under-us by compact's stale guard, file
     untouched; restoring the acked bytes lets the
     same db value compact and the data survives
     (the streamed-verify fallback is no longer
     reachable through an external flip) *)
  let refused =
    match D.compact db3 path with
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
  die (D.compact db3 path);
  check "corrupt directory refused replaced-under-us, restore lands"
    (refused && untouched
     && lookup_ok db3 "big" 42 400
     && lookup_ok db3 "small" 12 2000);
  let db4 = die (D.load path) in
  check "reload after corrupt-directory refusal+restore"
    (List.length (die (D.select_all db4 "mid")) = 5010
     && lookup_ok db4 "mid" 5009 200
     && lookup_ok db4 "small" 12 2000);
  (* tiny directories of varying payload length: save,
     then compact streams the tiny old frame and reload
     verifies *)
  let tiny_ok = ref true in
  for name_len = 1 to 40 do
    let tpath =
      Filename.concat dir
        (Printf.sprintf "tiny%d.duck" name_len)
    in
    let tname = String.make name_len 't' in
    let tdb = D.open_db () in
    die (D.create_table tdb tname [ "id"; "v" ]);
    die (D.create_index tdb tname "id");
    for i = 0 to 4 do
      die
        (D.insert tdb tname
           [ D.Int (Int64.of_int i); D.Text (body "tiny" i 50) ])
    done;
    die (D.save tdb tpath);
    if old_streamed tdb <> 0 then tiny_ok := false;
    let tframe = dir_frame_len tpath in
    die (D.compact tdb tpath);
    if old_streamed tdb <> tframe then tiny_ok := false;
    let tdb2 = die (D.load tpath) in
    if List.length (die (D.select_all tdb2 tname)) <> 5 then
      tiny_ok := false
  done;
  check "tiny old frames stream at every length" !tiny_ok;
  (* empty db: the shortest directory payload *)
  let epath = Filename.concat dir "empty.duck" in
  let edb = D.open_db () in
  die (D.save edb epath);
  let eframe = dir_frame_len epath in
  die (D.compact edb epath);
  let edb2 = die (D.load epath) in
  ignore edb2;
  check "empty db streams shortest old frame"
    (old_streamed edb = eframe && eframe < 64);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
