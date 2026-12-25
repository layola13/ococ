(* Phase 153: incremental compaction eighteenth
   substep -- materialize segment payloads streamed,
   never materialized whole.  Phases 148-152 streamed
   segment/index/journal emission, old-frame
   verification and journal batch replay, but the
   first touch of a lazy table still read each of its
   segment frames whole twice over: the raw frame
   string and the payload copy [read_frame_at] cuts
   out of it, before [parse_segment] decoded the rows
   (themselves retained) out of that payload -- for a
   segment bounded only by the ~4 MiB segment cap, on
   every cold start that touches the table.  A segment
   frame on a lane64 format is now checksum-verified
   streamed through a bounded 16 KiB buffer first (a
   corrupt segment still fails before any row is
   used, with the same message), then its rows are
   decoded straight from the file through the same
   bounded buffer; the cell strings are the rows being
   materialized anyway.  Cached segments and the
   MD5-trailer format keep the whole-frame read, and
   [materialize_streamed_bytes] reports the segment
   payload bytes a table's materialization parsed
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

let streamed db table = D.materialize_streamed_bytes db table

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

let () =
  let dir = temp_dir "duck_phase153" in
  (* big: one ~3.2 MiB segment; the save's segment
     streamed count is the exact payload total the
     cold materialization must report *)
  let path = Filename.concat dir "big.duck" in
  let db0 = D.open_db () in
  die (D.create_table db0 "big" [ "id"; "v" ]);
  die (D.create_index db0 "big" "id");
  for i = 0 to 7999 do die (D.insert db0 "big" (row "big" i 400)) done;
  die (D.save db0 path);
  let big_bytes = segment_streamed db0 in
  Printf.printf "big segment payload %d bytes, file %d\n%!"
    big_bytes (file_size path);
  let db = die (D.load path) in
  check "lazy table streams nothing before first touch"
    (streamed db "big" = 0
     && not (D.table_materialized db "big"));
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  let rows = die (D.select_all db "big") in
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf "big materialize allocated %.0f bytes\n%!"
    alloc_delta;
  check "materialize streams the exact segment payload"
    (streamed db "big" = big_bytes && big_bytes > 3_000_000);
  check "materialize allocates far under the old copies"
    (alloc_delta < 11_000_000.0);
  check "materialized rows intact"
    (List.length rows = 8000
     && List.nth rows 0 = row "big" 0 400
     && List.nth rows 4000 = row "big" 4000 400
     && List.nth rows 7999 = row "big" 7999 400
     && die (D.lookup_by db "big" "id" (D.Int 7999L))
        = [ row "big" 7999 400 ]);
  let _ = die (D.select_all db "big") in
  check "second touch does not recount"
    (streamed db "big" = big_bytes);
  (* multi-table: materializing one table streams only
     its segments; the rest sum to the save total *)
  let mpath = Filename.concat dir "multi.duck" in
  let mdb0 = D.open_db () in
  die (D.create_table mdb0 "mid" [ "id"; "v" ]);
  die (D.create_index mdb0 "mid" "id");
  for i = 0 to 2999 do die (D.insert mdb0 "mid" (row "mid" i 200)) done;
  die (D.create_table mdb0 "plain" [ "id"; "v" ]);
  for i = 0 to 1999 do
    die (D.insert mdb0 "plain" (row "plain" i 200))
  done;
  die (D.create_table mdb0 "tiny" [ "id"; "v" ]);
  for i = 0 to 9 do die (D.insert mdb0 "tiny" (row "tiny" i 50)) done;
  die (D.save mdb0 mpath);
  let multi_bytes = segment_streamed mdb0 in
  let mdb = die (D.load mpath) in
  let mid_rows = die (D.select_all mdb "mid") in
  check "one table materializes only its own segments"
    (List.length mid_rows = 3000
     && streamed mdb "mid" > 500_000
     && streamed mdb "mid" < multi_bytes
     && streamed mdb "plain" = 0
     && streamed mdb "tiny" = 0
     && not (D.table_materialized mdb "plain"));
  let _ = die (D.select_all mdb "plain") in
  let _ = die (D.select_all mdb "tiny") in
  check "all tables materialized sum to the save total"
    (streamed mdb "mid" + streamed mdb "plain"
     + streamed mdb "tiny" = multi_bytes);
  (* overlay insert + keyed update on a lazy table fold
     over the streamed segments *)
  let odb = die (D.load mpath) in
  die (D.insert odb "mid" (row "mid" 3000 200));
  ignore
    (die
       (D.update_by_key odb "mid" "id" (D.Int 42L) (fun _ ->
         row "mid" 42 777)));
  let orows = die (D.select_all odb "mid") in
  check "overlay folds over streamed materialization"
    (List.length orows = 3001
     && streamed odb "mid" = streamed mdb "mid"
     && streamed odb "mid" > 500_000
     && List.nth orows 42 = row "mid" 42 777
     && List.nth orows 3000 = row "mid" 3000 200);
  (* edge cells: null, int64 extremes, empty/short text
     and text crossing the 16 KiB buffer boundary *)
  let epath = Filename.concat dir "edge.duck" in
  let edb0 = D.open_db () in
  die (D.create_table edb0 "edge" [ "id"; "v"; "w" ]);
  let edge_rows =
    [ [ D.Int 0L; D.Null; D.Text "" ];
      [ D.Int Int64.min_int; D.Int Int64.max_int; D.Text "abc" ];
      [ D.Int (-1L); D.Text (body "edge" 2 16370); D.Null ];
      [ D.Int 3L; D.Text (body "edge" 3 16384);
        D.Text (body "edge" 33 16400) ];
      [ D.Int 4L; D.Text (body "edge" 4 100000); D.Int 5L ] ]
  in
  List.iter (fun r -> die (D.insert edb0 "edge" r)) edge_rows;
  die (D.save edb0 epath);
  let edge_bytes = segment_streamed edb0 in
  let edb = die (D.load epath) in
  check "edge cells materialize exact and streamed"
    (die (D.select_all edb "edge") = edge_rows
     && streamed edb "edge" = edge_bytes && edge_bytes > 100_000);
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
  let srows = die (D.select_all sdb "segs") in
  check "multi-segment materialization streams every segment"
    (List.length srows = 12000
     && streamed sdb "segs" = segs_bytes
     && segs_bytes > 4_194_304
     && List.nth srows 11999 = row "segs" 11999 400);
  (* delete_where materializes first, streamed *)
  let ddb = die (D.load mpath) in
  let removed =
    die
      (D.delete_where ddb "plain" (function
         | D.Int i :: _ -> i < 10L
         | _ -> false))
  in
  check "delete_where materializes streamed"
    (removed = 10
     && streamed ddb "plain" = streamed mdb "plain"
     && streamed ddb "plain" > 0
     && List.length (die (D.select_all ddb "plain")) = 1990);
  (* corrupt one byte inside the big segment: load stays
     lazy, materialization fails streamed verification
     with the same message, nothing counted, file and
     lazy state untouched *)
  let cpath = Filename.concat dir "corrupt.duck" in
  write_bytes cpath (file_bytes path);
  let data = Bytes.of_string (file_bytes cpath) in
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
  Bytes.set data (at + 100)
    (Char.chr (Char.code (Bytes.get data (at + 100)) lxor 1));
  write_bytes cpath (Bytes.unsafe_to_string data);
  let csize = file_size cpath in
  let cdb = die (D.load cpath) in
  (match D.select_all cdb "big" with
   | Error msg ->
       Printf.printf "corrupt segment error: %s\n%!" msg;
       check "corrupt segment fails streamed verify"
         (at > 0 && contains msg "frame checksum mismatch")
   | Ok _ -> check "corrupt segment fails streamed verify" false);
  check "failed materialize counts only prior segments, stays lazy"
    (streamed cdb "big" > 0
     && streamed cdb "big" < big_bytes
     && not (D.table_materialized cdb "big")
     && file_size cpath = csize);
  (* save after materialization, reload, materialize
     again: exact against the second save's total *)
  die (D.save db path);
  let db2 = die (D.load path) in
  let rows2 = die (D.select_all db2 "big") in
  check "roundtrip materialization streams exact again"
    (List.length rows2 = 8000
     && streamed db2 "big" = big_bytes
     && List.nth rows2 7999 = row "big" 7999 400);
  (* empty table, empty db, unknown table *)
  let xpath = Filename.concat dir "empty.duck" in
  let xdb0 = D.open_db () in
  die (D.create_table xdb0 "empty" [ "id"; "v" ]);
  die (D.save xdb0 xpath);
  let xdb = die (D.load xpath) in
  check "empty table materializes streaming nothing"
    (die (D.select_all xdb "empty") = []
     && streamed xdb "empty" = 0
     && streamed xdb "nope" = 0);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
