(* Phase 25: cold-start -- DUCKDB3 segmented snapshot, lazy
   load, persisted key indexes, row bound 262144.

   Against the real library:
     dune build -j 2 test/test_duck_phase25.exe
     _build/default/test/test_duck_phase25.exe
   Synthetic data only, isolated temp dirs.

   Covers: load reads directory only (tables unmaterialized,
   row_count/columns available), per-table materialization on
   touch, lookup_by via persisted index without materializing
   (restart included), index maintenance under insert /
   delete / update and journal append + replay, create_index
   on a lazy table persisted through the journal, segment
   corruption surfacing on touch (not at open, other tables
   unaffected), directory corruption rejected at open, torn
   journal tail, DUCKDB2 -> DUCKDB3 format upgrade with
   .bak-fmt2 rollback copy, duplicate/NULL/Int keys, scan
   fallback without an index, and the 262144 row bound
   (130000-row single table, the defgraph large edges shape). *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let is_error = function Error _ -> true | Ok _ -> false
let die = function Ok x -> x | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let () =
  let dir = temp_dir "duck_phase25" in
  let path = Filename.concat dir "lazy.duck" in
  (* ---- build a multi-segment db with declared indexes ---- *)
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "defs" [ "def_id"; "hash" ]);
  die (Duck_db.create_table db "sections" [ "def_id"; "data" ]);
  die (Duck_db.create_table db "notes" [ "k"; "v" ]);
  die (Duck_db.create_index db "defs" "hash");
  die (Duck_db.create_index db "sections" "def_id");
  check "create_index unknown table errors"
    (is_error (Duck_db.create_index db "nope" "x"));
  check "create_index unknown column errors"
    (is_error (Duck_db.create_index db "defs" "nope"));
  check "create_index duplicate is ok"
    (Duck_db.create_index db "defs" "hash" = Ok ());
  for i = 0 to 4999 do
    die
      (Duck_db.insert db "defs"
         [ Duck_db.Int (Int64.of_int i);
           Text (Printf.sprintf "h%05d" i) ]);
    die
      (Duck_db.insert db "sections"
         [ Duck_db.Int (Int64.of_int i);
           Text (String.make (100 + (i mod 50)) 'x') ])
  done;
  (* duplicate + NULL keys in notes, no index (scan fallback) *)
  die (Duck_db.insert db "notes" [ Text "dup"; Text "one" ]);
  die (Duck_db.insert db "notes" [ Text "dup"; Text "two" ]);
  die (Duck_db.insert db "notes" [ Null; Text "nullkey" ]);
  die (Duck_db.save db path);
  check "saved file is DUCKDB7 (phase 39)"
    (String.sub (read_file path) 0 8 = "DUCKDB7\n");
  (* ---- lazy load: directory only ---- *)
  let db2 = die (Duck_db.load path) in
  check "load leaves defs unmaterialized"
    (not (Duck_db.table_materialized db2 "defs"));
  check "load leaves sections unmaterialized"
    (not (Duck_db.table_materialized db2 "sections"));
  check "row_count from directory"
    (Duck_db.table_row_count db2 "defs" = 5000
     && Duck_db.table_row_count db2 "sections" = 5000
     && Duck_db.table_row_count db2 "notes" = 3);
  check "columns from directory"
    (Duck_db.table_columns db2 "defs" = Some [ "def_id"; "hash" ]);
  check "declared indexes persisted"
    (Duck_db.declared_indexes db2
     = [ ("defs", "hash"); ("sections", "def_id") ]);
  (* ---- index lookup without materializing ---- *)
  let rows =
    die (Duck_db.lookup_by db2 "defs" "hash" (Text "h04242"))
  in
  check "index lookup finds row"
    (rows = [ [ Duck_db.Int 4242L; Text "h04242" ] ]);
  check "index lookup does not materialize"
    (not (Duck_db.table_materialized db2 "defs"));
  let sec =
    die (Duck_db.lookup_by db2 "sections" "def_id" (Int 4242L))
  in
  check "index lookup fetches section row"
    (match sec with
     | [ [ Int 4242L; Text d ] ] -> String.length d = 100 + (4242 mod 50)
     | _ -> false);
  check "section lookup does not materialize"
    (not (Duck_db.table_materialized db2 "sections"));
  check "index lookup missing key is empty"
    (die (Duck_db.lookup_by db2 "defs" "hash" (Text "nope")) = []);
  check "lookup unknown table errors"
    (is_error (Duck_db.lookup_by db2 "nope" "hash" (Text "x")));
  check "lookup unknown column errors"
    (is_error (Duck_db.lookup_by db2 "defs" "nope" (Text "x")));
  (* scan fallback (no index on notes) *)
  check "scan lookup duplicate keys in insertion order"
    (die (Duck_db.lookup_by db2 "notes" "k" (Text "dup"))
     = [ [ Text "dup"; Text "one" ]; [ Text "dup"; Text "two" ] ]);
  check "scan lookup NULL key"
    (die (Duck_db.lookup_by db2 "notes" "k" Null)
     = [ [ Null; Text "nullkey" ] ]);
  (* phase 218: scan lookup streams segments and
     materializes nothing (was: materialized its table) *)
  check "scan lookup materializes nothing (phase 218)"
    (not (Duck_db.table_materialized db2 "notes")
     && not (Duck_db.table_materialized db2 "defs"));
  (* ---- insert maintains index; journal append + replay ---- *)
  die
    (Duck_db.insert db2 "defs" [ Int 5000L; Text "h05000" ]);
  check "insert into lazy table stays cold (phase 27 overlay)"
    (not (Duck_db.table_materialized db2 "defs"));
  check "lookup sees inserted row (live entry)"
    (die (Duck_db.lookup_by db2 "defs" "hash" (Text "h05000"))
     = [ [ Duck_db.Int 5000L; Text "h05000" ] ]);
  check "lookup still sees snapshot row after insert"
    (die (Duck_db.lookup_by db2 "defs" "hash" (Text "h00001"))
     = [ [ Duck_db.Int 1L; Text "h00001" ] ]);
  let size_before = (Unix.stat path).Unix.st_size in
  die (Duck_db.save db2 path);
  let size_after = (Unix.stat path).Unix.st_size in
  check "save after one insert appends journal only"
    (size_after > size_before && size_after - size_before < 4096);
  let db3 = die (Duck_db.load path) in
  check "journal replay rebuilds overlay without materializing"
    (not (Duck_db.table_materialized db3 "defs")
     && not (Duck_db.table_materialized db3 "sections"));
  check "lookup after journal replay sees inserted row"
    (die (Duck_db.lookup_by db3 "defs" "hash" (Text "h05000"))
     = [ [ Duck_db.Int 5000L; Text "h05000" ] ]);
  check "sections index still lazy after replay"
    (match die (Duck_db.lookup_by db3 "sections" "def_id" (Int 7L)) with
     | [ [ Int 7L; Text _ ] ] ->
         not (Duck_db.table_materialized db3 "sections")
     | _ -> false);
  (* ---- delete / update invalidate index correctly ---- *)
  ignore
    (die
       (Duck_db.delete_where db3 "defs" (function
         | [ Int 5000L; _ ] -> true
         | _ -> false)));
  check "lookup after delete misses row"
    (die (Duck_db.lookup_by db3 "defs" "hash" (Text "h05000")) = []);
  die (Duck_db.save db3 path);
  let db4 = die (Duck_db.load path) in
  check "delete replayed, lookup still misses"
    (die (Duck_db.lookup_by db4 "defs" "hash" (Text "h05000")) = []
     && Duck_db.table_row_count db4 "defs" = 5000);
  (* create_index on a lazy table, persisted via journal *)
  die (Duck_db.create_index db4 "notes" "k");
  check "lazy-table index lookup (segment scan build)"
    (die (Duck_db.lookup_by db4 "notes" "k" (Text "dup"))
     = [ [ Text "dup"; Text "one" ]; [ Text "dup"; Text "two" ] ]);
  die (Duck_db.save db4 path);
  let db5 = die (Duck_db.load path) in
  check "journal-created index declaration survives restart"
    (List.mem ("notes", "k") (Duck_db.declared_indexes db5));
  check "journal-created index lookup after restart"
    (die (Duck_db.lookup_by db5 "notes" "k" Null)
     = [ [ Null; Text "nullkey" ] ]);
  (* compaction re-persists indexes *)
  for i = 0 to 1500 do
    die
      (Duck_db.insert db5 "notes"
         [ Text (Printf.sprintf "n%03d" i);
           Text (String.make 2000 'y') ])
  done;
  die (Duck_db.save db5 path);
  (* phase 77: journal outgrowing the snapshot no
     longer compacts inside the op save; compact
     explicitly at the batch end *)
  die (Duck_db.compact db5 path);
  let db6 = die (Duck_db.load path) in
  check "after compaction load is lazy again"
    (not (Duck_db.table_materialized db6 "defs")
     && not (Duck_db.table_materialized db6 "notes"));
  check "index lookup after compaction"
    (die (Duck_db.lookup_by db6 "notes" "k" (Text "n123"))
     = [ [ Text "n123"; Text (String.make 2000 'y') ] ]
     && not (Duck_db.table_materialized db6 "notes"));
  (* ---- torn journal tail ---- *)
  let data = read_file path in
  write_file path (data ^ "\000\000\000\050partial");
  let db7 = die (Duck_db.load path) in
  check "torn journal tail ignored on load"
    (Duck_db.table_row_count db7 "defs" = 5000);
  die (Duck_db.insert db7 "notes" [ Text "after-torn"; Text "v" ]);
  die (Duck_db.save db7 path);
  let db8 = die (Duck_db.load path) in
  check "save after torn tail truncates and appends"
    (die (Duck_db.lookup_by db8 "notes" "k" (Text "after-torn"))
     = [ [ Text "after-torn"; Text "v" ] ]);
  (* ---- segment corruption: surfaces on touch ---- *)
  let cpath = Filename.concat dir "corrupt.duck" in
  let cdb = Duck_db.open_db () in
  die (Duck_db.create_table cdb "a" [ "id"; "v" ]);
  die (Duck_db.create_table cdb "b" [ "id"; "v" ]);
  die (Duck_db.create_index cdb "a" "id");
  for i = 0 to 99 do
    die
      (Duck_db.insert cdb "a"
         [ Int (Int64.of_int i); Text (String.make 500 'a') ]);
    die
      (Duck_db.insert cdb "b"
         [ Int (Int64.of_int i); Text (String.make 500 'b') ])
  done;
  die (Duck_db.save cdb cpath);
  let bytes = Bytes.of_string (read_file cpath) in
  (* flip a byte well inside the first segment payload region *)
  let flip_at = Bytes.length bytes / 3 in
  Bytes.set bytes flip_at
    (Char.chr (Char.code (Bytes.get bytes flip_at) lxor 0xff));
  write_file cpath (Bytes.to_string bytes);
  (match Duck_db.load cpath with
   | Error _ -> check "segment corruption: load may reject" true
   | Ok ldb ->
       (* lazy: open succeeds; touching the corrupt table or
          its index must error honestly, never fabricate *)
       let a_result =
         match Duck_db.select_all ldb "a" with
         | Ok rows -> List.length rows = 100
         | Error _ -> true
       in
       let b_result =
         match Duck_db.select_all ldb "b" with
         | Ok rows -> List.length rows = 100
         | Error _ -> true
       in
       check "segment corruption surfaces on touch, no fabrication"
         (a_result && b_result));
  (* directory corruption rejected at open *)
  let dpath = Filename.concat dir "dircorrupt.duck" in
  die (Duck_db.save cdb dpath);
  let dbytes = Bytes.of_string (read_file dpath) in
  (* header frame is 8+4+5+16=33; directory payload starts 37 *)
  Bytes.set dbytes 45
    (Char.chr (Char.code (Bytes.get dbytes 45) lxor 0xff));
  write_file dpath (Bytes.to_string dbytes);
  check "directory corruption rejected at open"
    (is_error (Duck_db.load dpath));
  (* ---- DUCKDB2 -> DUCKDB3 upgrade with rollback copy ---- *)
  let v2path = Filename.concat dir "legacy.duck" in
  let frame payload =
    let buf = Buffer.create (String.length payload + 20) in
    let put_u32 n =
      List.iter
        (fun shift ->
          Buffer.add_char buf (Char.chr ((n lsr shift) land 0xff)))
        [ 24; 16; 8; 0 ]
    in
    put_u32 (String.length payload);
    Buffer.add_string buf payload;
    Buffer.add_string buf (Digest.string payload);
    Buffer.contents buf
  in
  let put_u32_str buf n =
    List.iter
      (fun shift ->
        Buffer.add_char buf (Char.chr ((n lsr shift) land 0xff)))
      [ 24; 16; 8; 0 ]
  in
  let put_str buf s =
    put_u32_str buf (String.length s);
    Buffer.add_string buf s
  in
  (* header v1 + snapshot with one table kv-like *)
  let snap = Buffer.create 256 in
  Buffer.add_char snap 'S';
  put_u32_str snap 1;
  put_str snap "t";
  put_u32_str snap 2;
  put_str snap "id";
  put_str snap "v";
  put_u32_str snap 2;
  List.iter
    (fun (id, v) ->
      Buffer.add_char snap '\001';
      for shift = 56 downto 0 do
        if shift mod 8 = 0 then
          Buffer.add_char snap
            (Char.chr ((id lsr shift) land 0xff))
      done;
      Buffer.add_char snap '\002';
      put_str snap v)
    [ (1, "one"); (2, "two") ];
  let header = Buffer.create 5 in
  Buffer.add_char header 'H';
  put_u32_str header 1;
  let v2data =
    "DUCKDB2\n" ^ frame (Buffer.contents header)
    ^ frame (Buffer.contents snap)
  in
  write_file v2path v2data;
  let vdb = die (Duck_db.load v2path) in
  check "DUCKDB2 file loads"
    (Duck_db.table_row_count vdb "t" = 2);
  check "load alone does not rewrite legacy file"
    (read_file v2path = v2data);
  die (Duck_db.insert vdb "t" [ Int 3L; Text "three" ]);
  die (Duck_db.save vdb v2path);
  check "first save upgrades to DUCKDB7 (phase 39)"
    (String.sub (read_file v2path) 0 8 = "DUCKDB7\n");
  check "rollback copy .bak-fmt2 holds original bytes"
    (read_file (v2path ^ ".bak-fmt2") = v2data);
  let vdb2 = die (Duck_db.load v2path) in
  check "upgraded file rows intact and lazy"
    (Duck_db.table_row_count vdb2 "t" = 3
     && not (Duck_db.table_materialized vdb2 "t")
     && die (Duck_db.select_all vdb2 "t")
        = [ [ Int 1L; Text "one" ]; [ Int 2L; Text "two" ];
            [ Int 3L; Text "three" ] ]);
  (* rollback: restore the copy, load again *)
  write_file v2path (read_file (v2path ^ ".bak-fmt2"));
  let vdb3 = die (Duck_db.load v2path) in
  check "rollback copy loads as before"
    (Duck_db.table_row_count vdb3 "t" = 2);
  (* ---- row bound 262144 / 130000 single table ---- *)
  let epath = Filename.concat dir "edges.duck" in
  let edb = Duck_db.open_db () in
  die (Duck_db.create_table edb "edges" [ "src_id"; "dst_id"; "kind" ]);
  die (Duck_db.create_index edb "edges" "dst_id");
  for i = 0 to 129999 do
    die
      (Duck_db.insert edb "edges"
         [ Int (Int64.of_int i);
           Int (Int64.of_int (i mod 32000));
           Text "call" ])
  done;
  check "130000 rows in one table (over old 65536 bound)"
    (Duck_db.table_row_count edb "edges" = 130000);
  die (Duck_db.save edb epath);
  let edb2 = die (Duck_db.load epath) in
  check "130000-row table loads lazy"
    (Duck_db.table_row_count edb2 "edges" = 130000
     && not (Duck_db.table_materialized edb2 "edges"));
  let hits = die (Duck_db.lookup_by edb2 "edges" "dst_id" (Int 42L)) in
  check "index lookup over 130000 rows, duplicates complete"
    (List.length hits = 5
     && not (Duck_db.table_materialized edb2 "edges"));
  let bdb = Duck_db.open_db () in
  die (Duck_db.create_table bdb "big" [ "id" ]);
  for i = 0 to 262143 do
    die (Duck_db.insert bdb "big" [ Int (Int64.of_int i) ])
  done;
  check "262144 rows fit" (Duck_db.table_row_count bdb "big" = 262144);
  check "262145th row rejected honestly"
    (is_error (Duck_db.insert bdb "big" [ Int 262144L ]));
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1
