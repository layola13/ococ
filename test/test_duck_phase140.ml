(* Phase 140: incremental compaction, fifth substep.
   Phase 139 kernel-copies the snapshot range so reused
   frames are not physically rewritten, but every
   preserving compaction still reads and checksum-
   verifies every reused byte -- for a long-lived
   process compacting repeatedly that read is the whole
   untouched database, every time.  This phase records
   a stat fingerprint (inode, size, mtime, ctime) of the
   base file whenever this db value has itself written
   the snapshot or verified every reused frame in it,
   and refreshes it across its own journal appends
   (which only extend the file past the snapshot).  A
   later preserving compaction whose base file still
   matches the fingerprint byte-for-byte in stat terms
   -- any in-place rewrite moves mtime, and restoring
   mtime with utimes moves ctime -- skips the
   verification read of reused frames already carried
   by the kernel copy.  A cold load records no
   fingerprint (lazy frames were never verified), so
   the first compaction after load verifies exactly as
   phase 136/137, and any stat mismatch falls back to
   verification, so a corrupt reused frame still fails
   before the rename.  No format change (DUCKDB7).
   Synthetic data only; never touches a real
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
         dead %d kernel_copied %d verify_skipped %d\n%!"
        s.D.cs_reused_tables s.D.cs_reused_bytes
        s.D.cs_rebuilt_bytes s.D.cs_dead_bytes
        s.D.cs_kernel_copied_bytes
        s.D.cs_verify_skipped_bytes;
      Some s
  | None -> None

(* bytes this process read through read syscalls
   (page-cache hits included), from /proc/self/io rchar;
   [None] where unavailable *)
let proc_rchar () =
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
                String.length line > 7
                && String.sub line 0 7 = "rchar: "
              then
                Int64.of_string_opt
                  (String.sub line 7 (String.length line - 7))
              else go ()
        in
        go ())
  with _ -> None

let with_read_delta f =
  let before = proc_rchar () in
  let r = f () in
  let after = proc_rchar () in
  let delta =
    match (before, after) with
    | Some b, Some a -> Some (Int64.sub a b)
    | _ -> None
  in
  (match delta with
   | Some d -> Printf.printf "read delta %Ld\n%!" d
   | None -> Printf.printf "read delta unavailable\n%!");
  (r, delta)

(* the verification read is gone: rchar still counts
   the kernel copy of the snapshot range on this
   filesystem (about the reused bytes), but not a
   second userspace read of every reused frame on top
   of it -- pre-phase-140 the delta was about twice
   the reused bytes.  Phase 282 adds one deliberate
   userspace read of the new base region after the
   snapshot save (recording the full-region digest
   that refuses same-size middle rewrites), about
   another reused-bytes worth; the stale check itself
   skips its digest read while the stat fingerprint
   matches.  So the bound is kernel copy + digest
   record + slack, and a returning verification read
   (about three times the reused bytes) still fails.
   Where rchar is unavailable the check passes on the
   stats alone, like phase 139's write delta *)
let read_far_below_reused s delta =
  match delta with
  | None -> true
  | Some d ->
      d
      < Int64.of_int
          (2 * s.D.cs_reused_bytes + (s.D.cs_reused_bytes / 4))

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

(* flip one byte inside big's segment payload, in
   place, same size *)
let corrupt_big path =
  let data = Bytes.of_string (file_bytes path) in
  let marker = "big-000042-" in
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
  let dir = temp_dir "duck_phase140" in
  (* same-process build + save wrote the snapshot, so
     the first compaction already knows its frames:
     no verification read of the reused bytes *)
  let path = Filename.concat dir "db.duck" in
  let db = build path in
  Printf.printf "fixture snapshot %d bytes\n%!"
    (Unix.stat path).Unix.st_size;
  touch_small db 0;
  die (D.save db path);
  let (), delta =
    with_read_delta (fun () -> die (D.compact db path))
  in
  check "same-process compaction reuses three tables"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_reused_bytes > 3_000_000
     | None -> false);
  check "same-process compaction skips verification read"
    (match D.last_compaction_stats db with
     | Some s ->
         s.D.cs_verify_skipped_bytes
         <= s.D.cs_kernel_copied_bytes
         && s.D.cs_verify_skipped_bytes
            >= s.D.cs_kernel_copied_bytes
               - s.D.cs_partial_reused_bytes
         && read_far_below_reused s delta
     | None -> false);
  (* journal appends between compactions refresh the
     fingerprint instead of voiding it *)
  touch_small db 1;
  die (D.save db path);
  touch_small db 2;
  die (D.save db path);
  let (), delta =
    with_read_delta (fun () -> die (D.compact db path))
  in
  check "append-then-compact still skips verification read"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_verify_skipped_bytes
            <= s.D.cs_kernel_copied_bytes
            && s.D.cs_verify_skipped_bytes
               >= s.D.cs_kernel_copied_bytes
                  - s.D.cs_partial_reused_bytes
         && read_far_below_reused s delta
     | None -> false);
  (* materialized big (phase 137 layout) skips too *)
  ignore (die (D.select_all db "big"));
  touch_small db 3;
  die (D.save db path);
  let (), delta =
    with_read_delta (fun () -> die (D.compact db path))
  in
  check "materialized reuse skips verification read"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_verify_skipped_bytes
            <= s.D.cs_kernel_copied_bytes
            && s.D.cs_verify_skipped_bytes
               >= s.D.cs_kernel_copied_bytes
                  - s.D.cs_partial_reused_bytes
         && read_far_below_reused s delta
     | None -> false);
  check "materialized big rows intact"
    (List.length (die (D.select_all db "big")) = 8000);
  (* directory growth (phase 138 slack) skips too *)
  for i = 1000 to 1099 do
    die
      (D.insert db "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done;
  die (D.save db path);
  let (), delta =
    with_read_delta (fun () -> die (D.compact db path))
  in
  check "grown-directory reuse skips verification read"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_verify_skipped_bytes
            <= s.D.cs_kernel_copied_bytes
            && s.D.cs_verify_skipped_bytes
               >= s.D.cs_kernel_copied_bytes
                  - s.D.cs_partial_reused_bytes
         && read_far_below_reused s delta
     | None -> false);
  let db2 = die (D.load path) in
  check "data intact after skipped-verify compactions"
    (List.length (die (D.select_all db2 "big")) = 8000
     && List.length (die (D.select_all db2 "mid")) = 1100
     && List.length (die (D.select_all db2 "small")) = 14
     && List.length (die (D.select_all db2 "plain")) = 2000);
  (match die (D.lookup_by db2 "big" "id" (D.Int 4242L)) with
   | [ [ D.Int 4242L; D.Text s ] ] ->
       check "reused row lookup" (s = body "big" 4242 400)
   | _ -> check "reused row lookup" false);
  (* cold load: lazy frames were never verified, so the
     first compaction verifies (read delta covers the
     reused bytes) and only the second skips *)
  let cpath = Filename.concat dir "cold.duck" in
  ignore (build cpath);
  let cdb = die (D.load cpath) in
  touch_small cdb 0;
  die (D.save cdb cpath);
  let (), delta =
    with_read_delta (fun () -> die (D.compact cdb cpath))
  in
  check "cold-load first compaction reuses three tables"
    (match stats cdb with
     | Some s -> s.D.cs_reused_tables = 3
     | None -> false);
  check "cold-load first compaction still verifies"
    (match (D.last_compaction_stats cdb, delta) with
     | Some s, Some d ->
         s.D.cs_verify_skipped_bytes = 0
         && d >= Int64.of_int (s.D.cs_reused_bytes / 2)
     | Some s, None -> s.D.cs_verify_skipped_bytes = 0
     | None, _ -> false);
  check "big stayed lazy through cold compaction"
    (not (D.table_materialized cdb "big"));
  touch_small cdb 1;
  die (D.save cdb cpath);
  let (), delta =
    with_read_delta (fun () -> die (D.compact cdb cpath))
  in
  check "cold-load second compaction skips verification read"
    (match stats cdb with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_verify_skipped_bytes
            <= s.D.cs_kernel_copied_bytes
            && s.D.cs_verify_skipped_bytes
               >= s.D.cs_kernel_copied_bytes
                  - s.D.cs_partial_reused_bytes
         && read_far_below_reused s delta
     | None -> false);
  (* corrupt reused segment after the fingerprint is
     established: stat mismatch falls back to
     verification and fails before the rename, file and
     journal untouched *)
  touch_small cdb 2;
  die (D.save cdb cpath);
  corrupt_big cpath;
  let before = file_bytes cpath in
  (match D.compact cdb cpath with
   | Error e ->
       check "corrupt segment fails despite fingerprint"
         (contains e "frame checksum mismatch")
   | Ok () -> check "corrupt segment fails despite fingerprint" false);
  check "failed compaction leaves file untouched"
    (file_bytes cpath = before);
  let frames, _ = D.journal_stats cdb in
  check "failed compaction keeps journal" (frames > 0);
  (* corrupt again with mtime restored via utimes:
     ctime still moves, verification still runs *)
  let upath = Filename.concat dir "utimes.duck" in
  let udb = build upath in
  touch_small udb 0;
  die (D.save udb upath);
  die (D.compact udb upath);
  touch_small udb 1;
  die (D.save udb upath);
  let st = Unix.stat upath in
  corrupt_big upath;
  Unix.utimes upath st.Unix.st_atime st.Unix.st_mtime;
  (match D.compact udb upath with
   | Error e ->
       check "mtime-restored corruption still fails"
         (contains e "frame checksum mismatch")
   | Ok () -> check "mtime-restored corruption still fails" false);
  (* metadata-only change (chmod): fingerprint mismatch
     falls back to verification, which passes *)
  let mpath = Filename.concat dir "chmod.duck" in
  let mdb = build mpath in
  touch_small mdb 0;
  die (D.save mdb mpath);
  die (D.compact mdb mpath);
  touch_small mdb 1;
  die (D.save mdb mpath);
  Unix.chmod mpath 0o640;
  let (), delta =
    with_read_delta (fun () -> die (D.compact mdb mpath))
  in
  check "chmod falls back to verification and succeeds"
    (match stats mdb with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_verify_skipped_bytes = 0
         && (match delta with
             | Some d ->
                 d >= Int64.of_int (s.D.cs_reused_bytes / 2)
             | None -> true)
     | None -> false);
  let mdb2 = die (D.load mpath) in
  check "chmod-fallback data intact"
    (List.length (die (D.select_all mdb2 "big")) = 8000
     && List.length (die (D.select_all mdb2 "small")) = 12);
  (* tiny db first save: no reuse *)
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
  check "tiny first save reuses nothing"
    (match stats tdb with
     | Some s ->
         s.D.cs_reused_tables = 0
         && s.D.cs_verify_skipped_bytes = 0
     | None -> false);
  let tdb2 = die (D.load tpath) in
  check "tiny db reloads"
    (List.length (die (D.select_all tdb2 "t")) = 10);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
