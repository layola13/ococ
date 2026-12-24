(* Phase 141: incremental compaction, sixth substep.
   Phase 139 kernel-copies the whole snapshot range
   into the temp file, so on reflink filesystems the
   dead frames inside it (superseded segments/indexes
   of changed tables, unused directory slack) share
   extents with the base and their physical space is
   reclaimed only at the next full rebuild; where the
   filesystem has no reflink the kernel copy physically
   writes those dead bytes where the phase-136 frame
   copy left sparse holes.  This phase punches holes
   (fallocate FALLOC_FL_PUNCH_HOLE|KEEP_SIZE) over the
   dead ranges of the temp file after every frame is
   written and verified and before the fsync+rename:
   the directory never points into a dead range, the
   base inode is untouched (shared extents are
   copy-on-write / deallocated only in the temp), and
   any punch failure is best-effort -- the bytes stay,
   exactly as phase 139, and the compaction still
   succeeds.  [last_compaction_stats] reports the dead
   range bytes punched.  No format change (DUCKDB7).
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

let count_occurrences s needle =
  let n = String.length s and m = String.length needle in
  let rec go i acc =
    if i + m > n then acc
    else if String.sub s i m = needle then go (i + m) (acc + 1)
    else go (i + 1) acc
  in
  go 0 0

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
         hole_punched %d\n%!"
        s.D.cs_reused_tables s.D.cs_reused_bytes
        s.D.cs_rebuilt_bytes s.D.cs_dead_bytes
        s.D.cs_kernel_copied_bytes
        s.D.cs_verify_skipped_bytes
        s.D.cs_hole_punched_bytes;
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

(* mutating plain (2000 rows, no index) supersedes its
   ~400 KiB segment: that frame is the dead range.
   Since phase 142 a pure append would prefix-reuse the
   segment instead, so the mutation deletes a row *)
let touch_plain db i =
  ignore
    (die
       (D.delete_where db "plain" (function
         | [ D.Int j; _ ] -> j = Int64.of_int (1 + i)
         | _ -> false)))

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
  let dir = temp_dir "duck_phase141" in
  let path = Filename.concat dir "db.duck" in
  let db = build path in
  Printf.printf "fixture snapshot %d bytes\n%!"
    (Unix.stat path).Unix.st_size;
  (* hardlink the base: punching shared extents in the
     temp must leave the base inode byte-identical *)
  let orig = Filename.concat dir "orig.duck" in
  Unix.link path orig;
  let orig_bytes = file_bytes orig in
  touch_plain db 0;
  die (D.save db path);
  die (D.compact db path);
  check "plain-touch compaction reuses three tables"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_kernel_copied_bytes = s.D.cs_reused_bytes
         && s.D.cs_dead_bytes > 300_000
     | None -> false);
  check "dead plain segment punched"
    (match D.last_compaction_stats db with
     | Some s ->
         s.D.cs_hole_punched_bytes > s.D.cs_dead_bytes / 2
         && s.D.cs_hole_punched_bytes <= s.D.cs_dead_bytes
     | None -> false);
  (* the superseded plain frame reads back as zeros:
     the deleted row's marker, present only in the dead
     frame, is gone from the file *)
  check "dead plain bytes zeroed"
    (count_occurrences (file_bytes path) "plain-000001-" = 0);
  (* compaction appends the pending journal frame to
     the base inode before the rename (phase 136
     behaviour); the snapshot prefix -- dead frame
     included -- must stay byte-identical, i.e.
     punching the temp's shared extents did not reach
     the base *)
  check "base inode untouched by punching"
    (let now = file_bytes orig in
     String.length now >= String.length orig_bytes
     && String.sub now 0 (String.length orig_bytes)
        = orig_bytes
     (* the dead marker still sits in the base snapshot
        prefix; the appended journal frame past it also
        carries the deleted row, so count the prefix *)
     && count_occurrences
          (String.sub now 0 (String.length orig_bytes))
          "plain-000001-"
        = 1);
  let db2 = die (D.load path) in
  check "data intact after punching"
    (List.length (die (D.select_all db2 "big")) = 8000
     && List.length (die (D.select_all db2 "mid")) = 1000
     && List.length (die (D.select_all db2 "small")) = 10
     && List.length (die (D.select_all db2 "plain")) = 1999);
  (match die (D.lookup_by db2 "big" "id" (D.Int 4242L)) with
   | [ [ D.Int 4242L; D.Text s ] ] ->
       check "reused row lookup" (s = body "big" 4242 400)
   | _ -> check "reused row lookup" false);
  (* second round: dead ranges accumulate (the first
     round's hole plus the newly superseded plain
     segment) and are punched again *)
  touch_plain db 1;
  die (D.save db path);
  die (D.compact db path);
  check "second compaction punches again"
    (match stats db with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_hole_punched_bytes > s.D.cs_dead_bytes / 2
         && s.D.cs_hole_punched_bytes <= s.D.cs_dead_bytes
     | None -> false);
  check "second round dead bytes zeroed"
    (count_occurrences (file_bytes path) "plain-000001-" = 0);
  (* cold load: lazy reuse, verification runs, dead
     ranges still punched, big stays lazy *)
  let cpath = Filename.concat dir "cold.duck" in
  ignore (build cpath);
  let cdb = die (D.load cpath) in
  touch_plain cdb 0;
  die (D.save cdb cpath);
  die (D.compact cdb cpath);
  check "cold-load compaction punches dead ranges"
    (match stats cdb with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_verify_skipped_bytes = 0
         && s.D.cs_hole_punched_bytes > s.D.cs_dead_bytes / 2
     | None -> false);
  check "big stayed lazy through cold compaction"
    (not (D.table_materialized cdb "big"));
  check "cold dead bytes zeroed"
    (count_occurrences (file_bytes cpath) "plain-000001-" = 0);
  (* directory growth into slack (phase 138): mid
     appends (prefix-reused since phase 142), its old
     index frame is dead *)
  for i = 1000 to 1099 do
    die
      (D.insert cdb "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done;
  die (D.save cdb cpath);
  die (D.compact cdb cpath);
  check "grown-directory compaction punches dead ranges"
    (match stats cdb with
     | Some s ->
         s.D.cs_reused_tables = 3
         && s.D.cs_hole_punched_bytes > s.D.cs_dead_bytes / 2
         && s.D.cs_hole_punched_bytes <= s.D.cs_dead_bytes
     | None -> false);
  check "live mid prefix bytes kept once"
    (count_occurrences (file_bytes cpath) "mid-000001-" = 1);
  (* corrupt reused segment: verification fails before
     any punching/rename, file and journal untouched *)
  touch_plain cdb 1;
  die (D.save cdb cpath);
  corrupt_big cpath;
  let before = file_bytes cpath in
  (match D.compact cdb cpath with
   | Error e ->
       check "corrupt segment fails compaction"
         (contains e "frame checksum mismatch")
   | Ok () -> check "corrupt segment fails compaction" false);
  check "failed compaction leaves file untouched"
    (file_bytes cpath = before);
  let frames, _ = D.journal_stats cdb in
  check "failed compaction keeps journal" (frames > 0);
  (* growth far past slack: honest full fallback,
     nothing punched, data intact *)
  let fpath = Filename.concat dir "fallback.duck" in
  let fdb = build fpath in
  for i = 1000 to 20999 do
    die
      (D.insert fdb "mid"
         [ D.Int (Int64.of_int i); D.Text (body "mid" i 200) ])
  done;
  die (D.save fdb fpath);
  die (D.compact fdb fpath);
  check "full fallback punches nothing"
    (match stats fdb with
     | Some s ->
         s.D.cs_reused_tables = 0
         && s.D.cs_hole_punched_bytes = 0
         && s.D.cs_dead_bytes = 0
     | None -> false);
  let fdb2 = die (D.load fpath) in
  check "fallback data intact"
    (List.length (die (D.select_all fdb2 "mid")) = 21000
     && List.length (die (D.select_all fdb2 "big")) = 8000);
  (* tiny db first save: no reuse, nothing punched *)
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
  check "tiny first save punches nothing"
    (match stats tdb with
     | Some s ->
         s.D.cs_reused_tables = 0
         && s.D.cs_hole_punched_bytes = 0
     | None -> false);
  let tdb2 = die (D.load tpath) in
  check "tiny db reloads"
    (List.length (die (D.select_all tdb2 "t")) = 10);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
