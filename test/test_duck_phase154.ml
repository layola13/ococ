(* Phase 154: incremental compaction nineteenth
   substep -- index-cache segment scan streamed, never
   materialized whole.  Phases 148-153 streamed
   segment/index/journal emission, old-frame
   verification, journal batch replay and lazy-table
   materialization, but building the hash cache for an
   index with no persisted segment (declared after the
   snapshot, e.g. a domain index added by an upgrade)
   still read every segment frame of the table whole
   twice over -- the raw frame string and the payload
   copy [read_frame_at] cuts out of it -- to extract
   one key cell per row, for a table bounded only by
   the row bound.  A segment frame on a lane64 format
   is now checksum-verified streamed through a bounded
   16 KiB buffer first (a corrupt segment still fails
   before any entry is used, with the same message),
   then scanned straight from the file through the
   same bounded buffer: non-key cells are skipped
   without allocating their text, the key cell is
   decoded, and the row bytes tee into one reused
   row-sized buffer for the MD5-prefix entry checksum,
   checks and messages mirroring the whole-payload
   scan.  The MD5-trailer format keeps the whole-frame
   read, and [index_cache_streamed_bytes] reports the
   segment payload bytes an index's cache builds have
   scanned streamed.  No format change (DUCKDB7).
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

let streamed db table column =
  D.index_cache_streamed_bytes db table column

let segment_streamed db =
  match D.last_compaction_stats db with
  | Some s -> s.D.cs_segment_streamed_bytes
  | None -> -1

let contains hay needle =
  let rec go i =
    i + String.length needle <= String.length hay
    && (String.sub hay i (String.length needle) = needle
        || go (i + 1))
  in
  go 0

let corrupt_at path needle =
  let data = Bytes.of_string (file_bytes path) in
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
  if at >= 0 then
    Bytes.set data (at + 100)
      (Char.chr (Char.code (Bytes.get data (at + 100)) lxor 1));
  write_bytes path (Bytes.unsafe_to_string data);
  at

let () =
  let dir = temp_dir "duck_phase154" in
  (* big: saved with no index, so the first lookup on
     an index declared after load builds the cache by
     scanning the segments; the save's segment streamed
     count is the exact payload total the scan must
     report *)
  let path = Filename.concat dir "big.duck" in
  let db0 = D.open_db () in
  die (D.create_table db0 "big" [ "id"; "v" ]);
  for i = 0 to 7999 do die (D.insert db0 "big" (row "big" i 400)) done;
  die (D.save db0 path);
  let big_bytes = segment_streamed db0 in
  Printf.printf "big segment payload %d bytes, file %d\n%!"
    big_bytes (file_size path);
  let db = die (D.load path) in
  die (D.create_index db "big" "id");
  check "declared index scans nothing before first lookup"
    (streamed db "big" "id" = 0
     && not (D.index_cache_built db "big" "id")
     && not (D.table_materialized db "big"));
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  let found = die (D.lookup_by db "big" "id" (D.Int 7999L)) in
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf "big cache scan allocated %.0f bytes\n%!"
    alloc_delta;
  check "cache scan streams the exact segment payload"
    (streamed db "big" "id" = big_bytes
     && big_bytes > 3_000_000);
  check "cache scan allocates far under the old copies"
    (alloc_delta < 3_500_000.0);
  check "scanned cache answers exact, table stays lazy"
    (found = [ row "big" 7999 400 ]
     && die (D.lookup_by db "big" "id" (D.Int 0L))
        = [ row "big" 0 400 ]
     && die (D.lookup_by db "big" "id" (D.Int 4000L))
        = [ row "big" 4000 400 ]
     && die (D.lookup_by db "big" "id" (D.Int 8000L)) = []
     && D.index_cache_built db "big" "id"
     && not (D.table_materialized db "big"));
  let _ = die (D.lookup_by db "big" "id" (D.Int 1L)) in
  check "second lookup does not recount"
    (streamed db "big" "id" = big_bytes);
  (* a second index on the same table scans the same
     segments under its own count *)
  die (D.create_index db "big" "v");
  check "second index scans exact under its own count"
    (die (D.lookup_by db "big" "v" (D.Text (body "big" 42 400)))
     = [ row "big" 42 400 ]
     && streamed db "big" "v" = big_bytes
     && streamed db "big" "id" = big_bytes
     && streamed db "big" "nope" = 0
     && streamed db "nope" "id" = 0);
  (* text keys with duplicates keep insertion order *)
  let tpath = Filename.concat dir "text.duck" in
  let tdb0 = D.open_db () in
  die (D.create_table tdb0 "t" [ "k"; "v" ]);
  for i = 0 to 2999 do
    die
      (D.insert tdb0 "t"
         [ D.Text (body "key" (i mod 100) 40);
           D.Int (Int64.of_int i) ])
  done;
  die (D.save tdb0 tpath);
  let text_bytes = segment_streamed tdb0 in
  let tdb = die (D.load tpath) in
  die (D.create_index tdb "t" "k");
  let dups =
    die (D.lookup_by tdb "t" "k" (D.Text (body "key" 7 40)))
  in
  check "text-key duplicates scan exact in insertion order"
    (List.length dups = 30
     && List.hd dups = [ D.Text (body "key" 7 40); D.Int 7L ]
     && List.nth dups 29
        = [ D.Text (body "key" 7 40); D.Int 2907L ]
     && streamed tdb "t" "k" = text_bytes
     && text_bytes > 100_000);
  (* overlay insert and keyed update reconcile over the
     scanned cache *)
  let odb = die (D.load path) in
  die (D.create_index odb "big" "id");
  die (D.insert odb "big" (row "big" 8000 200));
  ignore
    (die
       (D.update_by_key odb "big" "id" (D.Int 42L) (fun _ ->
         row "big" 42 777)));
  check "overlay folds over scanned cache"
    (die (D.lookup_by odb "big" "id" (D.Int 42L))
     = [ row "big" 42 777 ]
     && die (D.lookup_by odb "big" "id" (D.Int 8000L))
        = [ row "big" 8000 200 ]
     && die (D.lookup_by odb "big" "id" (D.Int 43L))
        = [ row "big" 43 400 ]
     && streamed odb "big" "id" = big_bytes
     && not (D.table_materialized odb "big"));
  (* keyed delete over the scanned cache *)
  let ddb = die (D.load path) in
  die (D.create_index ddb "big" "id");
  let removed = die (D.delete_by_key ddb "big" "id" (D.Int 42L)) in
  check "keyed delete folds over scanned cache"
    (removed = 1
     && die (D.lookup_by ddb "big" "id" (D.Int 42L)) = []
     && die (D.lookup_by ddb "big" "id" (D.Int 43L))
        = [ row "big" 43 400 ]
     && streamed ddb "big" "id" = big_bytes);
  (* edge keys: null, int64 extremes, text crossing the
     16 KiB buffer boundary, key not in first column *)
  let epath = Filename.concat dir "edge.duck" in
  let edb0 = D.open_db () in
  die (D.create_table edb0 "edge" [ "v"; "k" ]);
  let edge_rows =
    [ [ D.Text "a"; D.Null ];
      [ D.Text "b"; D.Int Int64.min_int ];
      [ D.Text "c"; D.Int Int64.max_int ];
      [ D.Text (body "edge" 3 16370); D.Text (body "k" 3 16400) ];
      [ D.Text "e"; D.Text (body "k" 4 100000) ] ]
  in
  List.iter (fun r -> die (D.insert edb0 "edge" r)) edge_rows;
  die (D.save edb0 epath);
  let edge_bytes = segment_streamed edb0 in
  let edb = die (D.load epath) in
  die (D.create_index edb "edge" "k");
  check "edge keys scan exact"
    (die (D.lookup_by edb "edge" "k" D.Null)
     = [ List.nth edge_rows 0 ]
     && die (D.lookup_by edb "edge" "k" (D.Int Int64.min_int))
        = [ List.nth edge_rows 1 ]
     && die (D.lookup_by edb "edge" "k" (D.Int Int64.max_int))
        = [ List.nth edge_rows 2 ]
     && die
          (D.lookup_by edb "edge" "k" (D.Text (body "k" 3 16400)))
        = [ List.nth edge_rows 3 ]
     && die
          (D.lookup_by edb "edge" "k" (D.Text (body "k" 4 100000)))
        = [ List.nth edge_rows 4 ]
     && streamed edb "edge" "k" = edge_bytes
     && edge_bytes > 100_000);
  (* multi-segment table past the ~4 MiB segment cap *)
  let spath = Filename.concat dir "segs.duck" in
  let sdb0 = D.open_db () in
  die (D.create_table sdb0 "segs" [ "id"; "v" ]);
  for i = 0 to 11999 do
    die (D.insert sdb0 "segs" (row "segs" i 400))
  done;
  die (D.save sdb0 spath);
  let segs_bytes = segment_streamed sdb0 in
  let sdb = die (D.load spath) in
  die (D.create_index sdb "segs" "id");
  check "multi-segment scan streams every segment"
    (die (D.lookup_by sdb "segs" "id" (D.Int 11999L))
     = [ row "segs" 11999 400 ]
     && streamed sdb "segs" "id" = segs_bytes
     && segs_bytes > 4_194_304);
  (* corrupt one byte in a later segment: the scan
     fails streamed verification with the same message,
     counts only the segments before it, builds no
     cache, file and lazy state untouched *)
  let cpath = Filename.concat dir "corrupt.duck" in
  write_bytes cpath (file_bytes spath);
  let at = corrupt_at cpath (body "segs" 10000 400) in
  let csize = file_size cpath in
  let cdb = die (D.load cpath) in
  die (D.create_index cdb "segs" "id");
  (match D.lookup_by cdb "segs" "id" (D.Int 1L) with
   | Error msg ->
       Printf.printf "corrupt segment error: %s\n%!" msg;
       check "corrupt segment fails streamed verify"
         (at > 0 && contains msg "frame checksum mismatch")
   | Ok _ -> check "corrupt segment fails streamed verify" false);
  check "failed scan counts only prior segments, no cache"
    (streamed cdb "segs" "id" > 0
     && streamed cdb "segs" "id" < segs_bytes
     && not (D.index_cache_built cdb "segs" "id")
     && not (D.table_materialized cdb "segs")
     && file_size cpath = csize);
  (* save after the scan persists the index; a reload
     probes it and scans nothing *)
  die (D.compact db path);
  let db2 = die (D.load path) in
  check "persisted index probes without scanning"
    (die (D.lookup_by db2 "big" "id" (D.Int 7999L))
     = [ row "big" 7999 400 ]
     && streamed db2 "big" "id" = 0
     && not (D.index_cache_built db2 "big" "id"));
  (* empty table *)
  let xpath = Filename.concat dir "empty.duck" in
  let xdb0 = D.open_db () in
  die (D.create_table xdb0 "empty" [ "id"; "v" ]);
  die (D.save xdb0 xpath);
  let empty_bytes = segment_streamed xdb0 in
  let xdb = die (D.load xpath) in
  die (D.create_index xdb "empty" "id");
  check "empty table scans its segment exact"
    (die (D.lookup_by xdb "empty" "id" (D.Int 1L)) = []
     && streamed xdb "empty" "id" = empty_bytes);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
