(* Phase 155: incremental compaction twentieth
   substep -- load directory frame streamed, never
   materialized whole.  Phases 147-154 streamed the
   compaction-side directory handling, segment/index/
   journal emission, old-frame verification, journal
   batch replay, lazy-table materialization and the
   index-cache segment scan, but [load] still read
   the snapshot directory frame whole twice over --
   the raw frame string and the payload copy
   [read_frame_at] cuts out of it -- before parsing
   the table/segment/index directory (dominated by
   the packed chunk tables, about 3% of the data)
   out of that payload, on every cold start.  A
   directory frame on a lane64 format is now
   checksum-verified streamed through a bounded
   16 KiB buffer first (a corrupt directory still
   fails before any of it is used, with the same
   message), then parsed straight from the file
   through the same bounded buffer, checks and
   messages mirroring the whole-payload parse; the
   chunk tables themselves stay resident, as before.
   The MD5-trailer format keeps the whole-frame
   read, and [load_directory_streamed_bytes] reports
   the directory payload bytes a load parsed
   streamed.  No format change (DUCKDB7).  Synthetic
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

let file_size path = (Unix.stat path).Unix.st_size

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

let row tag i len =
  [ D.Int (Int64.of_int i); D.Text (body tag i len) ]

(* the directory frame follows the 8-byte magic and
   the header frame (4 + 5 + 8); its length prefix is
   the exact payload length a streamed load must
   report *)
let directory_payload_len path =
  let data = file_bytes path in
  let at = 8 + 4 + 5 + 8 in
  (Char.code data.[at] lsl 24)
  lor (Char.code data.[at + 1] lsl 16)
  lor (Char.code data.[at + 2] lsl 8)
  lor Char.code data.[at + 3]

let contains hay needle =
  let rec go i =
    i + String.length needle <= String.length hay
    && (String.sub hay i (String.length needle) = needle
        || go (i + 1))
  in
  go 0

let () =
  let dir = temp_dir "duck_phase155" in
  (* big: 12000 rows x 400B; the packed chunk tables
     make the directory payload well over 100 KiB *)
  let path = Filename.concat dir "big.duck" in
  let db0 = D.open_db () in
  check "fresh db streams no directory"
    (D.load_directory_streamed_bytes db0 = 0);
  die (D.create_table db0 "big" [ "id"; "v" ]);
  for i = 0 to 11999 do die (D.insert db0 "big" (row "big" i 400)) done;
  (* an index makes the table packed, which is what
     puts the chunk tables in the directory *)
  die (D.create_index db0 "big" "id");
  die (D.save db0 path);
  let dir_len = directory_payload_len path in
  Printf.printf "big directory payload %d bytes, file %d\n%!"
    dir_len (file_size path);
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  let db = die (D.load path) in
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf "big load allocated %.0f bytes\n%!" alloc_delta;
  check "load streams the exact directory payload"
    (D.load_directory_streamed_bytes db = dir_len
     && dir_len > 100_000);
  check "load allocates far under the old copies"
    (alloc_delta < 350_000.0);
  check "streamed directory keeps table lazy and exact"
    (not (D.table_materialized db "big")
     && List.length (die (D.select_all db "big")) = 12000
     && D.table_materialized db "big");
  (* a journal tail past the snapshot: the directory
     still streams exact and the tail replays *)
  die (D.insert db "big" (row "big" 12000 200));
  die (D.save db path);
  let db2 = die (D.load path) in
  check "journal tail load streams directory, row present"
    (D.load_directory_streamed_bytes db2 = dir_len
     && List.length (die (D.select_all db2 "big")) = 12001);
  (* several tables plus persisted indexes: names,
     columns, segment and index entries all parse
     streamed; probes answer without materializing *)
  let mpath = Filename.concat dir "multi.duck" in
  let mdb0 = D.open_db () in
  die (D.create_table mdb0 "alpha" [ "id"; "v" ]);
  die (D.create_table mdb0 "beta" [ "k"; "w"; "n" ]);
  die (D.create_table mdb0 "empty" [ "id" ]);
  for i = 0 to 2999 do
    die (D.insert mdb0 "alpha" (row "alpha" i 300))
  done;
  for i = 0 to 999 do
    die
      (D.insert mdb0 "beta"
         [ D.Text (body "key" i 40); D.Text (body "beta" i 120);
           D.Int (Int64.of_int i) ])
  done;
  die (D.create_index mdb0 "alpha" "id");
  die (D.create_index mdb0 "beta" "k");
  die (D.save mdb0 mpath);
  let mdir_len = directory_payload_len mpath in
  let mdb = die (D.load mpath) in
  check "multi-table directory streams exact"
    (D.load_directory_streamed_bytes mdb = mdir_len
     && mdir_len > 10_000
     && D.declared_indexes mdb
        = [ ("alpha", "id"); ("beta", "k") ]
     && not (D.table_materialized mdb "alpha")
     && not (D.table_materialized mdb "beta"));
  check "streamed directory probes and rows exact"
    (die (D.lookup_by mdb "alpha" "id" (D.Int 2999L))
     = [ row "alpha" 2999 300 ]
     && die
          (D.lookup_by mdb "beta" "k" (D.Text (body "key" 42 40)))
        = [ [ D.Text (body "key" 42 40);
              D.Text (body "beta" 42 120); D.Int 42L ] ]
     && die (D.select_all mdb "empty") = []
     && List.length (die (D.select_all mdb "beta")) = 1000);
  (* save after a streamed load round-trips: the next
     load streams the same directory length *)
  die (D.compact mdb mpath);
  let mdb2 = die (D.load mpath) in
  check "round-trip load streams same directory"
    (D.load_directory_streamed_bytes mdb2
     = directory_payload_len mpath
     && List.length (die (D.select_all mdb2 "alpha")) = 3000);
  (* corrupt one byte inside the directory payload:
     streamed verification fails with the same
     message, file untouched *)
  let cpath = Filename.concat dir "corrupt.duck" in
  let data = Bytes.of_string (file_bytes path) in
  let at = 8 + 4 + 5 + 8 + 4 + 100 in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 1));
  write_bytes cpath (Bytes.unsafe_to_string data);
  let csize = file_size cpath in
  (match D.load cpath with
   | Error msg ->
       Printf.printf "corrupt directory error: %s\n%!" msg;
       check "corrupt directory fails streamed verify"
         (contains msg "frame checksum mismatch"
          && file_size cpath = csize)
   | Ok _ -> check "corrupt directory fails streamed verify" false);
  (* empty db: a small directory still streams exact *)
  let xpath = Filename.concat dir "empty.duck" in
  let xdb0 = D.open_db () in
  die (D.save xdb0 xpath);
  let xdir_len = directory_payload_len xpath in
  let xdb = die (D.load xpath) in
  check "empty db directory streams exact"
    (D.load_directory_streamed_bytes xdb = xdir_len
     && xdir_len > 0);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
