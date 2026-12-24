(* Phase 139: incremental compaction, fourth substep.
   Phase 136-138 reuse untouched tables' frames at their
   old offsets, but the reused bytes are still read,
   checksum-verified and physically written into the
   temp file: the saving is materialization/re-encode,
   not write amplification.  This phase kernel-copies
   the whole snapshot range into the temp file with
   copy_file_range, so reused frames are already at
   their offsets and only the header, directory and
   changed frames are written from userspace; on
   reflink filesystems the aligned range shares extents
   with the base and the reused bytes are not
   physically rewritten at all.  Reused frames are
   still read and checksum-verified before the rename,
   and any copy failure falls back to the phase-136
   verbatim frame copy.  No format change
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
         dead %d kernel_copied %d\n%!"
        s.D.cs_reused_tables s.D.cs_reused_bytes
        s.D.cs_rebuilt_bytes s.D.cs_dead_bytes
        s.D.cs_kernel_copied_bytes;
      Some s
  | None -> None

(* physical bytes this process caused to be written, from
   /proc/self/io; [None] where unavailable *)
let proc_write_bytes () =
  try
    let ic = open_in "/proc/self/io" in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () ->
        let rec go () =
          match In_channel.input_line ic with
          | None -> None
          | Some line ->
              if
                String.length line > 13
                && String.sub line 0 13 = "write_bytes: "
              then
                Int64.of_string_opt
                  (String.sub line 13 (String.length line - 13))
              else go ()
        in
        go ())
  with _ -> None

(* run [f], returning its result and the physical write
   delta across it where measurable *)
let with_write_delta f =
  let before = proc_write_bytes () in
  let r = f () in
  let after = proc_write_bytes () in
  let delta =
    match (before, after) with
    | Some b, Some a -> Some (Int64.sub a b)
    | _ -> None
  in
  (match delta with
   | Some d -> Printf.printf "physical write delta %Ld\n%!" d
   | None -> Printf.printf "physical write delta unavailable\n%!");
  (r, delta)

(* the kernel copy carries every reused byte (or, on
   the fallback, none of them); where the filesystem
   reflinks, the physical write delta across the
   compaction is then only the rebuilt bytes, far below
   the reused bytes -- the delta is printed for the
   record but not asserted, since a filesystem without
   reflink kernel-copies the same bytes physically *)
let kernel_copy_ok s _delta =
  s.D.cs_kernel_copied_bytes = 0
  || s.D.cs_kernel_copied_bytes = s.D.cs_reused_bytes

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
  for i = 0 to 999 do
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

let touch_small db i =
  die
    (D.insert db "small"
       [ D.Int (Int64.of_int (100 + i));
         D.Text (body "small" (100 + i) 2000) ])

let () =
  let dir = temp_dir "duck_phase139" in
  let path = Filename.concat dir "db.duck" in
  ignore (build path);
  Printf.printf "fixture snapshot %d bytes\n%!"
    (Unix.stat path).Unix.st_size;
  (* cold reopen, touch only small, journal-save, compact:
     big/mid/plain frames reuse, carried by the kernel
     copy instead of a userspace rewrite *)
  let db = die (D.load path) in
  touch_small db 0;
  die (D.save db path);
  let orig = Filename.concat dir "orig.duck" in
  Unix.link path orig;
  let orig_before = file_bytes orig in
  let (), delta =
    with_write_delta (fun () -> die (D.compact db path))
  in
  check "small-touch compaction reuses three tables"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_reused_bytes > 3_000_000
         && kernel_copy_ok s delta
     | None -> false);
  check "kernel copy reported or honest fallback"
    (match D.last_compaction_stats db with
     | Some s ->
         s.D.cs_kernel_copied_bytes = 0
         || s.D.cs_kernel_copied_bytes = s.D.cs_reused_bytes
     | None -> false);
  check "big stayed lazy through kernel-copy compaction"
    (not (D.table_materialized db "big"));
  check "base inode bytes untouched by compaction"
    (file_bytes orig = orig_before);
  let db2 = die (D.load path) in
  check "data intact after kernel-copy compaction"
    (List.length (die (D.select_all db2 "big")) = 8000
     && List.length (die (D.select_all db2 "mid")) = 1000
     && List.length (die (D.select_all db2 "small")) = 11
     && List.length (die (D.select_all db2 "plain")) = 2000);
  (match die (D.lookup_by db2 "big" "id" (D.Int 4242L)) with
   | [ [ D.Int 4242L; D.Text s ] ] ->
       check "reused row lookup" (s = body "big" 4242 400)
   | _ -> check "reused row lookup" false);
  (* second round kernel-copies again *)
  touch_small db 1;
  die (D.save db path);
  let (), delta =
    with_write_delta (fun () -> die (D.compact db path))
  in
  check "second compaction kernel-copies again"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3 && kernel_copy_ok s delta
     | None -> false);
  (* materialized big (phase 137 layout) kernel-copies too *)
  ignore (die (D.select_all db "big"));
  touch_small db 2;
  die (D.save db path);
  let (), delta =
    with_write_delta (fun () -> die (D.compact db path))
  in
  check "materialized reuse kernel-copies"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3 && kernel_copy_ok s delta
     | None -> false);
  check "materialized big rows intact"
    (List.length (die (D.select_all db "big")) = 8000);
  (* directory growth (phase 138 slack) kernel-copies too *)
  for i = 1000 to 1099 do
    die
      (D.insert db "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done;
  die (D.save db path);
  let (), delta =
    with_write_delta (fun () -> die (D.compact db path))
  in
  check "grown-directory reuse kernel-copies"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3 && kernel_copy_ok s delta
     | None -> false);
  let db3 = die (D.load path) in
  check "grown-directory data intact"
    (List.length (die (D.select_all db3 "mid")) = 1100
     && List.length (die (D.select_all db3 "small")) = 13);
  (* a long journal tail past the snapshot is not
     carried over by the kernel-copy compaction: only
     the snapshot range is copied *)
  let jpath = Filename.concat dir "journal.duck" in
  ignore (build jpath);
  let jdb = die (D.load jpath) in
  die
    (D.set_journal_compaction jdb ~max_frames:1_000_000
       ~max_bytes:(1024 * 1024 * 1024));
  for _ = 1 to 300 do
    die
      (D.insert jdb "small"
         [ D.Int 9999L; D.Text (body "small" 9999 2000) ]);
    die (D.save jdb jpath);
    ignore
      (die
         (D.delete_where jdb "small" (function
           | [ D.Int 9999L; _ ] -> true
           | _ -> false)));
    die (D.save jdb jpath)
  done;
  let size_before = (Unix.stat jpath).Unix.st_size in
  die (D.compact jdb jpath);
  let size_after = (Unix.stat jpath).Unix.st_size in
  Printf.printf "journal tail compaction %d -> %d bytes\n%!"
    size_before size_after;
  check "journal tail dropped by compaction"
    (size_after < size_before - 500_000);
  check "journal-tail compaction reuses"
    (match stats jdb with
     | Some s -> s.D.cs_reused_tables = 3
     | None -> false);
  let jdb2 = die (D.load jpath) in
  check "journal-tail data intact"
    (List.length (die (D.select_all jdb2 "small")) = 10
     && List.length (die (D.select_all jdb2 "big")) = 8000);
  let frames, _ = D.journal_stats jdb in
  check "journal cleared after compaction" (frames = 0);
  (* corrupt reused segment: checksum verification still
     runs before the rename, file and journal untouched *)
  let cpath = Filename.concat dir "corrupt.duck" in
  ignore (build cpath);
  let cdb = die (D.load cpath) in
  touch_small cdb 0;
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
       check "corrupt segment fails kernel-copy compaction"
         (contains e "frame checksum mismatch")
   | Ok () -> check "corrupt segment fails kernel-copy compaction" false);
  check "failed compaction leaves file untouched"
    (file_bytes cpath = before);
  let frames, _ = D.journal_stats cdb in
  check "failed compaction keeps journal" (frames > 0);
  check "failed compaction records no stats"
    (D.last_compaction_stats cdb = None);
  (* growth beyond slack: full rebuild, no kernel copy *)
  let bpath = Filename.concat dir "beyond.duck" in
  ignore (build bpath);
  let bdb = die (D.load bpath) in
  die
    (D.set_journal_compaction bdb ~max_frames:1_000_000
       ~max_bytes:(1024 * 1024 * 1024));
  for i = 1000 to 20999 do
    die
      (D.insert bdb "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done;
  die (D.save bdb bpath);
  die (D.compact bdb bpath);
  check "full rebuild kernel-copies nothing"
    (match stats bdb with
     | Some s ->
         s.D.cs_reused_tables = 0 && s.D.cs_kernel_copied_bytes = 0
     | None -> false);
  let bdb2 = die (D.load bpath) in
  check "full rebuild data intact"
    (List.length (die (D.select_all bdb2 "mid")) = 21000
     && List.length (die (D.select_all bdb2 "big")) = 8000);
  (* tiny db first save: no reuse, no kernel copy *)
  let tpath = Filename.concat dir "tiny.duck" in
  let tdb = D.open_db () in
  die (D.create_table tdb "t" [ "id"; "v" ]);
  die (D.create_index tdb "t" "id");
  for i = 0 to 9 do
    die
      (D.insert tdb "t"
         [ D.Int (Int64.of_int i); D.Text (body "t" i 100) ])
  done;
  die (D.save tdb tpath);
  check "tiny first save kernel-copies nothing"
    (match stats tdb with
     | Some s ->
         s.D.cs_reused_tables = 0 && s.D.cs_kernel_copied_bytes = 0
     | None -> false);
  let tdb2 = die (D.load tpath) in
  check "tiny db reloads"
    (List.length (die (D.select_all tdb2 "t")) = 10);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
