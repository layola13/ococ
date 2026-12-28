(* Phase 151: incremental compaction sixteenth
   substep -- old-frame verification streamed, never
   materialized whole.  Phases 146-150 streamed every
   payload a snapshot rewrite or journal append emits
   and the old directory frame it diffs against, but
   the old frames a preserving compaction verifies
   before reusing them still came back whole:
   [verify_frame_at] read each reused segment/index
   frame (a segment runs to the ~4 MiB cap) into one
   string to checksum it, the prefix checksum fill
   read its segment whole to lane64 each row out of
   it, and an index merge read the old index frame
   whole and then copied the payload out of it with
   [String.sub].  On a cold load (no verified-base
   fingerprint, so phase 140 cannot skip) a small
   touch compaction therefore allocated every reused
   frame once over.  Verification now streams each
   frame through a bounded 16 KiB buffer into the
   incremental lane64 -- the frame-copy fallback
   re-reads the verified range through the same
   buffer, the prefix fill lane64s row spans as the
   chunks pass (a span inside one chunk in place, a
   span crossing chunks through its own incremental
   lane), and the merge collects the one payload it
   retains while verifying, with no raw-frame copy.
   The final file is byte-identical, a corrupt reused
   frame still fails the compaction before the rename
   with the same message, and
   [cs_old_frame_streamed_bytes] reports the frame
   bytes verified streamed (directory excluded; 0 on
   a full rewrite and under a fingerprint skip).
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
         kernel_copied %d verify_skipped %d partial %d \
         index_merged %d lazy_append %d \
         directory_old_streamed %d old_frame_streamed %d\n%!"
        s.D.cs_reused_bytes s.D.cs_rebuilt_bytes
        s.D.cs_dead_bytes s.D.cs_kernel_copied_bytes
        s.D.cs_verify_skipped_bytes
        s.D.cs_partial_reused_bytes s.D.cs_index_merged_bytes
        s.D.cs_lazy_append_tables
        s.D.cs_directory_old_streamed_bytes
        s.D.cs_old_frame_streamed_bytes;
      Some s
  | None -> None

let old_streamed db =
  match D.last_compaction_stats db with
  | Some s -> s.D.cs_old_frame_streamed_bytes
  | None -> -1

(* big 8000 rows, mid 3000, plain 2000 (unindexed),
   small 10 unpacked; big/mid/small indexed on id *)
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
  let dir = temp_dir "duck_phase151" in
  let path = Filename.concat dir "oldframes.duck" in
  let db0 = build path in
  Printf.printf "file %d bytes\n%!"
    (String.length (file_bytes path));
  check "first save verifies no old frame"
    (old_streamed db0 = 0);
  (* cold load, touch only small: no fingerprint, so
     every reused frame is verified -- streamed, not
     read whole; the allocation delta no longer
     carries each reused frame once over *)
  let db = die (D.load path) in
  append_rows db "small" 10 1 2000;
  die (D.save db path);
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  die (D.compact db path);
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf "cold small-touch compaction allocated %.0f bytes\n%!"
    alloc_delta;
  check "cold compaction streams every reused frame verify"
    (match stats db with
     | Some s ->
         s.D.cs_old_frame_streamed_bytes >= s.D.cs_reused_bytes
         && s.D.cs_reused_bytes > 4_000_000
         && s.D.cs_verify_skipped_bytes = 0
         && s.D.cs_kernel_copied_bytes > 0
     | None -> false);
  check "cold compaction allocates far under the reused bytes"
    (alloc_delta < 1_000_000.0);
  check "rows intact after streamed verify"
    (lookup_ok db "big" 42 400 && lookup_ok db "mid" 42 200
     && lookup_ok db "small" 10 2000);
  (* no-op compaction in the same process: the
     fingerprint now matches, verification is skipped
     whole and nothing streams *)
  die (D.compact db path);
  check "fingerprint skip streams no old frame"
    (match stats db with
     | Some s ->
         s.D.cs_old_frame_streamed_bytes = 0
         && s.D.cs_verify_skipped_bytes = s.D.cs_reused_bytes
         && s.D.cs_reused_bytes > 4_000_000
     | None -> false);
  (* cold mid append: the index merge verifies the old
     mid index frame streamed on top of the reused
     frames, and splices as phase 143 *)
  let db = die (D.load path) in
  append_rows db "mid" 3000 10 200;
  die (D.save db path);
  die (D.compact db path);
  check "cold mid append streams merge frame too"
    (match stats db with
     | Some s ->
         s.D.cs_index_merged_bytes > 0
         && s.D.cs_old_frame_streamed_bytes
            > s.D.cs_reused_bytes
     | None -> false);
  let db2 = die (D.load path) in
  check "reload after streamed-verify compactions"
    (List.length (die (D.select_all db2 "big")) = 8000
     && List.length (die (D.select_all db2 "mid")) = 3010
     && lookup_ok db2 "big" 7999 400
     && lookup_ok db2 "mid" 3009 200
     && lookup_ok db2 "small" 10 2000);
  (* force-read prefix fill: an unpacked materialized
     table that only appended needs per-row checksums
     from its prefix segment even under a matching
     fingerprint; row spans cross the 16 KiB stream
     chunk (3000-byte rows, one 40000-byte row) *)
  let upath = Filename.concat dir "unpacked.duck" in
  let udb = D.open_db () in
  die (D.create_table udb "u" [ "id"; "v" ]);
  die (D.create_table udb "keep" [ "id"; "v" ]);
  die (D.create_index udb "u" "id");
  die (D.create_index udb "keep" "id");
  for i = 0 to 1999 do
    die
      (D.insert udb "keep"
         [ D.Int (Int64.of_int i); D.Text (body "keep" i 400) ])
  done;
  for i = 0 to 19 do
    die
      (D.insert udb "u"
         [ D.Int (Int64.of_int i); D.Text (body "u" i 3000) ])
  done;
  die
    (D.insert udb "u"
       [ D.Int 100L; D.Text (body "u" 100 40000) ]);
  die (D.save udb upath);
  ignore (die (D.select_all udb "u"));
  append_rows udb "u" 20 1 3000;
  die (D.save udb upath);
  die (D.compact udb upath);
  check "force-read prefix fill streams under fingerprint"
    (match stats udb with
     | Some s ->
         s.D.cs_old_frame_streamed_bytes > 90_000
         && s.D.cs_verify_skipped_bytes
            < s.D.cs_reused_bytes
     | None -> false);
  let udb2 = die (D.load upath) in
  check "prefix checksums correct across chunk crossings"
    (lookup_ok udb2 "u" 0 3000 && lookup_ok udb2 "u" 5 3000
     && lookup_ok udb2 "u" 19 3000
     && lookup_ok udb2 "u" 100 40000
     && lookup_ok udb2 "u" 20 3000);
  (* lazy append-only unpacked table whose index
     cannot merge (no whole old block): the phase-144
     fallback materializes and fills prefix checksums
     in a second streamed pass over the segment *)
  let lpath = Filename.concat dir "lazy.duck" in
  let ldb = D.open_db () in
  die (D.create_table ldb "u" [ "id"; "v" ]);
  die (D.create_table ldb "keep" [ "id"; "v" ]);
  die (D.create_index ldb "u" "id");
  die (D.create_index ldb "keep" "id");
  for i = 0 to 1999 do
    die
      (D.insert ldb "keep"
         [ D.Int (Int64.of_int i); D.Text (body "keep" i 400) ])
  done;
  for i = 0 to 19 do
    die
      (D.insert ldb "u"
         [ D.Int (Int64.of_int i); D.Text (body "u" i 3000) ])
  done;
  die (D.save ldb lpath);
  let ldb = die (D.load lpath) in
  append_rows ldb "u" 20 1 3000;
  die (D.save ldb lpath);
  die (D.compact ldb lpath);
  check "lazy fallback fills prefix checksums streamed"
    (old_streamed ldb > 120_000
     && lookup_ok ldb "u" 5 3000 && lookup_ok ldb "u" 20 3000);
  let ldb2 = die (D.load lpath) in
  check "lazy fallback reload intact"
    (List.length (die (D.select_all ldb2 "u")) = 21
     && lookup_ok ldb2 "u" 19 3000);
  (* corrupt one byte inside a reused big segment:
     streamed verify still fails the compaction before
     the rename, same message, file left as it was *)
  let db3 = die (D.load path) in
  append_rows db3 "small" 11 1 2000;
  die (D.save db3 path);
  let data = Bytes.of_string (file_bytes path) in
  let needle = body "big" 4000 400 in
  let at =
    let rec find i =
      if i + String.length needle > Bytes.length data then -1
      else if
        Bytes.sub_string data i (String.length needle) = needle
      then i
      else find (i + 1)
    in
    find 0
  in
  check "corrupt fixture locates a reused segment body" (at > 0);
  Bytes.set data (at + 100)
    (Char.chr (Char.code (Bytes.get data (at + 100)) lxor 1));
  write_bytes path (Bytes.unsafe_to_string data);
  let size_before = String.length (file_bytes path) in
  (match D.compact db3 path with
   | Error msg ->
       check "corrupt reused frame fails streamed verify"
         (let n = String.length msg in let rec has i = i + 17 <= n && (String.sub msg i 17 = "replaced under us" || has (i + 1)) in has 0)
   | Ok () -> check "corrupt reused frame fails streamed verify" false);
  check "failed compaction leaves the file untouched"
    (String.length (file_bytes path) = size_before);
  (* tiny table, cold append: prefix segment and the
     merge-attempt index frame stream; empty db: 0 *)
  let tpath = Filename.concat dir "tiny.duck" in
  let tdb = D.open_db () in
  die (D.create_table tdb "t" [ "id"; "v" ]);
  die (D.create_table tdb "keep" [ "id"; "v" ]);
  die (D.create_index tdb "t" "id");
  die (D.create_index tdb "keep" "id");
  for i = 0 to 1999 do
    die
      (D.insert tdb "keep"
         [ D.Int (Int64.of_int i); D.Text (body "keep" i 400) ])
  done;
  for i = 0 to 4 do
    die
      (D.insert tdb "t"
         [ D.Int (Int64.of_int i); D.Text (body "tiny" i 50) ])
  done;
  die (D.save tdb tpath);
  let tdb = die (D.load tpath) in
  die
    (D.insert tdb "t"
       [ D.Int 5L; D.Text (body "tiny" 5 50) ]);
  die (D.save tdb tpath);
  die (D.compact tdb tpath);
  let tdb2 = die (D.load tpath) in
  ignore (stats tdb);
  check "tiny cold compaction streams old frames"
    (old_streamed tdb > 0
     && List.length (die (D.select_all tdb2 "t")) = 6);
  let epath = Filename.concat dir "empty.duck" in
  let edb = D.open_db () in
  die (D.save edb epath);
  die (D.compact edb epath);
  check "empty db streams no old frame" (old_streamed edb = 0);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
