(* Phase 158: the phase-43 whole-segment unchanged
   sync fast path no longer serializes the candidates
   into a segment-sized buffer to memcmp against the
   verified segment payload.  Each segment allocated
   one exact-size [Bytes] (up to the ~4 MiB segment
   cap) on every unchanged full sync, and a candidate
   row longer than the stored row wrote past that
   buffer instead of falling through to the merge.
   Candidates are now compared in place against the
   verified payload: header, per-row length prefix
   (exact size and canonical varint width) and the
   canonical compact cell encodings, so no
   segment-sized allocation is made and any mismatch
   -- including a longer candidate row -- falls
   through to the merge-join exactly as a memcmp
   mismatch did.  [sync_segment_inplace_compare_bytes]
   reports the payload bytes of segments proven equal
   in place.  No format change (DUCKDB7).  Synthetic
   data only; never touches a real opencode.db. *)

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

let body i len =
  let s = Printf.sprintf "big-%06d-" i in
  s ^ String.make (max 0 (len - String.length s)) 'x'

let row i = [ D.Int (Int64.of_int i); D.Text (body i 200) ]

(* big 30000 rows indexed on id (packed segments);
   the segment payloads total several MiB *)
let build path =
  let db = D.open_db () in
  die (D.create_table db "big" [ "id"; "body" ]);
  die (D.create_index db "big" "id");
  for i = 0 to 29999 do
    die (D.insert db "big" (row i))
  done;
  die (D.save db path)

let () =
  let dir = temp_dir "duck_phase158" in
  let path = Filename.concat dir "db.duck" in
  build path;
  let candidates = List.init 30000 row in
  let db = die (D.load path) in
  let warm = die (D.sync_rows db "big" "id" candidates) in
  let compared1 = D.sync_segment_inplace_compare_bytes db in
  Printf.printf "warm unchanged %d compared %d\n%!"
    warm.D.unchanged_count compared1;
  check "unchanged sync proven in place"
    (warm.D.unchanged_count = 30000
     && warm.D.added_keys = [] && warm.D.modified_keys = []
     && warm.D.deleted_keys = []);
  check "segment payloads compared in place"
    (compared1 > 1_000_000);
  check "big stayed lazy through unchanged sync"
    (not (D.table_materialized db "big"));
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  let again = die (D.sync_rows db "big" "id" candidates) in
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  let compared2 = D.sync_segment_inplace_compare_bytes db in
  Printf.printf "second sync alloc %.0f compared %d\n%!"
    alloc_delta compared2;
  check "second unchanged sync exact"
    (again.D.unchanged_count = 30000);
  check "compared bytes accumulate per sync"
    (compared2 = 2 * compared1);
  check "unchanged sync allocation bounded"
    (alloc_delta < 8_000_000.0);
  (* a longer candidate row: mismatch falls through to
     the merge (the old serialization wrote past its
     segment-sized buffer here) *)
  let longer =
    List.mapi
      (fun i r ->
        if i = 0 then
          [ D.Int 0L; D.Text (body 0 300) ]
        else r)
      candidates
  in
  let changed = die (D.sync_rows db "big" "id" longer) in
  check "longer candidate row is a modification"
    (changed.D.modified_keys = [ D.Int 0L ]
     && changed.D.unchanged_count = 29999
     && changed.D.added_keys = []
     && changed.D.deleted_keys = []);
  check "mismatch in first segment compares nothing"
    (D.sync_segment_inplace_compare_bytes db = compared2);
  check "modified row reads back"
    (match die (D.lookup_by db "big" "id" (D.Int 0L)) with
     | [ [ D.Int 0L; D.Text s ] ] -> s = body 0 300
     | _ -> false);
  (* sync back, compact, reload: fast path again *)
  let back = die (D.sync_rows db "big" "id" candidates) in
  check "sync back modifies the same row"
    (back.D.modified_keys = [ D.Int 0L ]
     && back.D.unchanged_count = 29999);
  die (D.save db path);
  let db2 = die (D.load path) in
  let reloaded = die (D.sync_rows db2 "big" "id" candidates) in
  check "reloaded sync still exact"
    (reloaded.D.unchanged_count = 30000
     && reloaded.D.added_keys = []
     && reloaded.D.modified_keys = []
     && reloaded.D.deleted_keys = []);
  (* a fresh snapshot reloads onto the fast path *)
  let fpath = Filename.concat dir "fresh.duck" in
  build fpath;
  let fdb = die (D.load fpath) in
  let fresh = die (D.sync_rows fdb "big" "id" candidates) in
  check "fresh reload unchanged sync in place"
    (fresh.D.unchanged_count = 30000
     && D.sync_segment_inplace_compare_bytes fdb > 1_000_000);
  (* added + deleted at equal count *)
  let swapped =
    List.init 29999 row @ [ row 30000 ]
  in
  let swap = die (D.sync_rows db2 "big" "id" swapped) in
  check "added and deleted keys exact"
    (swap.D.added_keys = [ D.Int 30000L ]
     && swap.D.deleted_keys = [ D.Int 29999L ]
     && swap.D.unchanged_count = 29999);
  (* duplicate candidate key still errors *)
  let dup = row 0 :: candidates in
  check "duplicate candidate key errors"
    (match D.sync_rows db2 "big" "id" dup with
     | Error _ -> true
     | Ok _ -> false);
  (* corrupt segment payload: sync fails, file
     untouched *)
  let xpath = Filename.concat dir "corrupt.duck" in
  build xpath;
  let data = Bytes.of_string (file_bytes xpath) in
  let pat = "big-000042-" in
  let m = String.length pat in
  let found = ref (-1) in
  for i = 0 to Bytes.length data - m do
    if !found < 0 && Bytes.sub_string data i m = pat then
      found := i
  done;
  assert (!found >= 0);
  let at = !found + 20 in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 1));
  write_bytes xpath (Bytes.unsafe_to_string data);
  let before = file_bytes xpath in
  let xdb = die (D.load xpath) in
  check "corrupt segment fails sync"
    (match D.sync_rows xdb "big" "id" candidates with
     | Error _ -> true
     | Ok _ -> false);
  check "corrupt sync leaves file untouched"
    (file_bytes xpath = before);
  (* empty table sync *)
  let epath = Filename.concat dir "empty.duck" in
  let edb = D.open_db () in
  die (D.create_table edb "e" [ "id"; "v" ]);
  die (D.create_index edb "e" "id");
  die (D.save edb epath);
  let edb2 = die (D.load epath) in
  let empty = die (D.sync_rows edb2 "e" "id" []) in
  check "empty sync unchanged zero"
    (empty.D.unchanged_count = 0
     && empty.D.added_keys = [] && empty.D.deleted_keys = []);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
