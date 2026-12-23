(* Phase 31: full-row cold lookup through the reused read
   buffer -- batch probe grouped by candidate index block,
   span-coalesced row fetch parsed in place, block-cache
   promotion on second single-key touch, fast row parse.

   Against the real library:
     dune build -j 2 test/test_duck_phase31.exe
     _build/default/test/test_duck_phase31.exe
   Synthetic data only, isolated temp dirs.

   Covers: cold batch full/meta lookup over multiple index
   blocks (key order, duplicates, missing, exact contents,
   no materialization), duplicate keys spanning block
   boundaries (batch fallback), adjacent-row span
   coalescing with mixed row sizes including a large row,
   interleaved single/batch lookups sharing the read
   buffer, overlay read-your-writes through the batch API,
   journal replay, and corruption surfacing (touched index
   block fails batch+single, untouched block still
   answers, corrupted row fails full batch while meta
   still answers). *)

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

let find_sub ?(from = 0) data needle =
  let n = String.length data and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub data i m = needle then Some i
    else go (i + 1)
  in
  go from

let find_last data needle =
  let rec go from acc =
    match find_sub ~from data needle with
    | None -> acc
    | Some i -> go (i + 1) (Some i)
  in
  go 0 None

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let n_defs = 3000
let hash_of i = Printf.sprintf "h%05d" i
let data_of i =
  let len = 200 + (i mod 97) in
  let head = Printf.sprintf "data%05d" i in
  head ^ String.make (len - String.length head) 'x'

let () =
  let dir = temp_dir "duck_phase31" in
  let path = Filename.concat dir "db.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "defs" [ "def_id"; "name"; "hash" ]);
  die (Duck_db.create_table db "sections" [ "def_id"; "data" ]);
  die (Duck_db.create_table db "dups" [ "k"; "v" ]);
  die (Duck_db.create_index db "defs" "def_id");
  die (Duck_db.create_index db "defs" "hash");
  die (Duck_db.create_index db "sections" "def_id");
  die (Duck_db.create_index db "dups" "k");
  for i = 0 to n_defs - 1 do
    die
      (Duck_db.insert db "defs"
         [ Duck_db.Int (Int64.of_int i);
           Text (Printf.sprintf "def_%05d" i);
           Text (hash_of i) ]);
    die
      (Duck_db.insert db "sections"
         [ Duck_db.Int (Int64.of_int i); Text (data_of i) ])
  done;
  (* one large row among small ones (span fetch mixing) *)
  die
    (Duck_db.insert db "sections"
       [ Duck_db.Int 9000L; Text (String.make 200000 'L') ]);
  (* duplicate key spanning several 512-entry index blocks *)
  for i = 0 to 1499 do
    die
      (Duck_db.insert db "dups"
         [ Duck_db.Text "same"; Int (Int64.of_int i) ])
  done;
  for i = 0 to 99 do
    die
      (Duck_db.insert db "dups"
         [ Duck_db.Text (Printf.sprintf "k%03d" i);
           Int (Int64.of_int i) ])
  done;
  die (Duck_db.save db path);

  (* ---- cold batch lookup over multiple blocks ---- *)
  let db2 = die (Duck_db.load path) in
  let sample = List.init 1000 (fun i -> (i * 2654435761 + 97) mod n_defs) in
  let hashes = List.map (fun i -> Duck_db.Text (hash_of i)) sample in
  let def_rows = die (Duck_db.lookup_many_by db2 "defs" "hash" hashes) in
  check "batch defs lookup count"
    (List.length def_rows = 1000
     && List.for_all (fun rows -> List.length rows = 1) def_rows);
  check "batch defs lookup exact ids in key order"
    (List.map2
       (fun i rows ->
         match rows with
         | [ [ Duck_db.Int id; _; Duck_db.Text h ] ] ->
             id = Int64.of_int i && h = hash_of i
         | _ -> false)
       sample def_rows
     |> List.for_all (fun x -> x));
  let ids =
    List.map
      (function
        | [ [ Duck_db.Int id; _; _ ] ] -> Duck_db.Int id
        | _ -> failwith "def row")
      def_rows
  in
  let sec_rows =
    die (Duck_db.lookup_many_by db2 "sections" "def_id" ids)
  in
  check "batch sections exact contents"
    (List.map2
       (fun i rows ->
         match rows with
         | [ [ _; Duck_db.Text d ] ] -> d = data_of i
         | _ -> false)
       sample sec_rows
     |> List.for_all (fun x -> x));
  check "batch lookup does not materialize"
    (not (Duck_db.table_materialized db2 "defs")
     && not (Duck_db.table_materialized db2 "sections"));
  let sec_metas =
    die (Duck_db.lookup_many_meta_by db2 "sections" "def_id" ids)
  in
  check "batch meta lengths match full rows"
    (List.map2
       (fun i metas ->
         match metas with
         | [ m ] ->
             m.Duck_db.meta_cells
             = [ Duck_db.Meta_int (Int64.of_int i);
                 Meta_text_len (String.length (data_of i)) ]
         | _ -> false)
       sample sec_metas
     |> List.for_all (fun x -> x));
  check "batch duplicates and missing keys"
    (match
       die
         (Duck_db.lookup_many_by db2 "sections" "def_id"
            [ Duck_db.Int 7L; Int 7L; Int 123456L; Int 0L ])
     with
     | [ [ [ _; Duck_db.Text a ] ]; [ [ _; Text b ] ]; [];
         [ [ _; Text c ] ] ] ->
         a = data_of 7 && b = a && c = data_of 0
     | _ -> false);
  check "batch empty key list"
    (die (Duck_db.lookup_many_by db2 "sections" "def_id" []) = []
     && die (Duck_db.lookup_many_meta_by db2 "sections" "def_id" [])
        = []);

  (* ---- span coalescing: adjacent ids + large row ---- *)
  let adjacent = List.init 200 (fun i -> Duck_db.Int (Int64.of_int (1000 + i))) in
  check "batch adjacent rows exact contents"
    (die (Duck_db.lookup_many_by db2 "sections" "def_id" adjacent)
     |> List.mapi (fun j rows ->
            match rows with
            | [ [ _; Duck_db.Text d ] ] -> d = data_of (1000 + j)
            | _ -> false)
     |> List.for_all (fun x -> x));
  check "batch mixed large and small rows"
    (match
       die
         (Duck_db.lookup_many_by db2 "sections" "def_id"
            [ Duck_db.Int 9000L; Int 5L; Int 9000L ])
     with
     | [ [ [ _; Duck_db.Text big ] ]; [ [ _; Text small ] ];
         [ [ _; Text big2 ] ] ] ->
         String.length big = 200000 && big = big2
         && small = data_of 5
     | _ -> false);

  (* ---- duplicate key spanning block boundaries ---- *)
  check "batch duplicate-span count and order"
    (match
       die
         (Duck_db.lookup_many_by db2 "dups" "k"
            [ Duck_db.Text "k042"; Text "same" ])
     with
     | [ [ [ _; Duck_db.Int 42L ] ]; dups ] ->
         List.length dups = 1500
         && (match (List.hd dups, List.nth dups 1499) with
             | [ _; Duck_db.Int 0L ], [ _; Int 1499L ] -> true
             | _ -> false)
     | _ -> false);
  check "batch duplicate-span meta count"
    (match
       die
         (Duck_db.lookup_many_meta_by db2 "dups" "k"
            [ Duck_db.Text "same" ])
     with
     | [ metas ] -> List.length metas = 1500
     | _ -> false);
  check "single duplicate-span count"
    (List.length
       (die (Duck_db.lookup_by db2 "dups" "k" (Text "same")))
     = 1500);

  (* ---- interleaved single/batch sharing the read buffer ---- *)
  check "single lookup after batch"
    (match
       die (Duck_db.lookup_by db2 "defs" "hash" (Text (hash_of 2500)))
     with
     | [ [ Duck_db.Int 2500L; _; _ ] ] -> true
     | _ -> false);
  check "single lookup repeated (promoted block)"
    (match
       die (Duck_db.lookup_by db2 "defs" "hash" (Text (hash_of 2501)))
     with
     | [ [ Duck_db.Int 2501L; _; _ ] ] ->
         (match
            die
              (Duck_db.lookup_by db2 "defs" "hash"
                 (Text (hash_of 2502)))
          with
          | [ [ Duck_db.Int 2502L; _; _ ] ] -> true
          | _ -> false)
     | _ -> false);
  check "batch after single lookups exact"
    (match
       die
         (Duck_db.lookup_many_by db2 "sections" "def_id"
            [ Duck_db.Int 2500L; Int 3L ])
     with
     | [ [ [ _; Duck_db.Text a ] ]; [ [ _; Text b ] ] ] ->
         a = data_of 2500 && b = data_of 3
     | _ -> false);
  check "single missing key is empty"
    (die (Duck_db.lookup_by db2 "defs" "hash" (Text "nope")) = []);

  (* ---- overlay read-your-writes through batch API ---- *)
  ignore
    (die
       (Duck_db.update_by_key db2 "sections" "def_id" (Int 42L)
          (fun _ -> [ Duck_db.Int 42L; Text "newdata42" ])));
  check "batch after cold update"
    (match
       die
         (Duck_db.lookup_many_by db2 "sections" "def_id"
            [ Duck_db.Int 43L; Int 42L ])
     with
     | [ [ [ _; Duck_db.Text d43 ] ]; [ [ _; Text "newdata42" ] ] ] ->
         d43 = data_of 43
     | _ -> false);
  die
    (Duck_db.insert db2 "sections"
       [ Duck_db.Int 7000L; Text "coldinsert" ]);
  check "batch after cold insert"
    (match
       die
         (Duck_db.lookup_many_by db2 "sections" "def_id"
            [ Duck_db.Int 7000L ])
     with
     | [ [ [ _; Duck_db.Text "coldinsert" ] ] ] -> true
     | _ -> false);
  die (Duck_db.save db2 path);
  let db3 = die (Duck_db.load path) in
  check "batch after journal replay"
    (match
       die
         (Duck_db.lookup_many_by db3 "sections" "def_id"
            [ Duck_db.Int 42L; Int 7000L ])
     with
     | [ [ [ _; Duck_db.Text "newdata42" ] ];
         [ [ _; Text "coldinsert" ] ] ] -> true
     | _ -> false);

  (* ---- corruption surfacing ---- *)
  let snap_path = Filename.concat dir "snap.duck" in
  ignore (die (Duck_db.select_all db3 "sections"));
  ignore (die (Duck_db.select_all db3 "defs"));
  die (Duck_db.save db3 snap_path);
  let clean = read_file snap_path in
  let corrupt_path label data =
    let p = Filename.concat dir label in
    write_file p data;
    p
  in
  (match find_last clean (hash_of 2500) with
   | None -> check "index block corruption errors (batch)" false
   | Some pos ->
       let p =
         corrupt_path "corrupt_block.duck" (flip clean (pos + 6))
       in
       let dbc = die (Duck_db.load p) in
       check "index block corruption errors (batch)"
         (is_error
            (Duck_db.lookup_many_by dbc "defs" "hash"
               [ Duck_db.Text (hash_of 1); Text (hash_of 2500) ]));
       check "index block corruption errors (single)"
         (is_error
            (Duck_db.lookup_by dbc "defs" "hash"
               (Text (hash_of 2500))));
       check "index block corruption errors (batch meta)"
         (is_error
            (Duck_db.lookup_many_meta_by dbc "defs" "hash"
               [ Duck_db.Text (hash_of 2500) ]));
       check "untouched index block still answers (batch)"
         (match
            die
              (Duck_db.lookup_many_by dbc "defs" "hash"
                 [ Duck_db.Text (hash_of 1); Text (hash_of 2) ])
          with
          | [ [ [ Duck_db.Int 1L; _; _ ] ];
              [ [ Duck_db.Int 2L; _; _ ] ] ] -> true
          | _ -> false));
  (match find_sub clean "data00044" with
   | None -> check "segment row corruption errors (batch)" false
   | Some pos ->
       let p =
         corrupt_path "corrupt_row.duck" (flip clean (pos + 9))
       in
       let dbc = die (Duck_db.load p) in
       check "segment row corruption errors (batch)"
         (is_error
            (Duck_db.lookup_many_by dbc "sections" "def_id"
               [ Duck_db.Int 1L; Int 44L ]));
       check "segment row corruption errors (single)"
         (is_error
            (Duck_db.lookup_by dbc "sections" "def_id" (Int 44L)));
       check "meta still answers over corrupted row (batch)"
         (match
            die
              (Duck_db.lookup_many_meta_by dbc "sections" "def_id"
                 [ Duck_db.Int 44L ])
          with
          | [ [ m ] ] ->
              m.Duck_db.meta_cells
              = [ Duck_db.Meta_int 44L;
                  Meta_text_len (String.length (data_of 44)) ]
          | _ -> false));

  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1
