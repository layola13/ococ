(* Phase 40: batch packed span/chunk cost.  The batch
   path now shares the verified sub-chunk cache with the
   single fetch: fully resident rows parse from cache
   views, span-verified needed sub-chunks are retained
   in the cache, and the batch plumbing (probe buckets,
   result slots, span scans) runs on arrays instead of
   allocating list plumbing per key.  No format change
   (DUCKDB7 as phase 39).  Corruption semantics match
   the single fetch exactly: bytes verified into the
   cache answer from the cache in both paths; every
   non-resident needed sub-chunk verifies in full from
   its span before use, gap sub-chunks are read but not
   verified, and a corrupt needed sub-chunk fails the
   whole batch.  Synthetic data only, isolated temp
   dirs. *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let is_error = function Error _ -> true | Ok _ -> false
let die = function Ok x -> x | Error e -> failwith e
let int_cell i = Duck_db.Int (Int64.of_int i)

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

let flip_byte path pos =
  let data = Bytes.of_string (read_file path) in
  Bytes.set data pos
    (Char.chr (Char.code (Bytes.get data pos) lxor 0xff));
  write_file path (Bytes.unsafe_to_string data)

let find_sub hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    if i + m > n then -1
    else if String.sub hay i m = needle then i
    else go (i + 1)
  in
  go 0

let () =
  let dir = temp_dir "duck_phase40" in
  let path = Filename.concat dir "dag.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "defs"
         [ "def_id"; "name"; "hash"; "sig_hash" ]);
  die (Duck_db.create_index db "defs" "def_id");
  die (Duck_db.create_index db "defs" "hash");
  let n_defs = 4000 in
  for i = 0 to n_defs - 1 do
    die (Duck_db.insert db "defs"
           [ int_cell i;
             Text ("def_" ^ string_of_int i);
             Text ("h" ^ string_of_int i);
             Text ("s" ^ string_of_int i) ])
  done;
  die (Duck_db.save db path);
  check "saved file still DUCKDB7 (no format change)"
    (String.sub (read_file path) 0 8 = "DUCKDB7\n");
  (* warm the chunk cache by single lookups (the two-hop
     shape), then batch the same rows by the other index *)
  let db = die (Duck_db.load path) in
  let scattered =
    List.init 1000 (fun i -> (i * 2654435761 + 97) mod n_defs)
  in
  let hashes =
    List.map
      (fun i ->
        match die (Duck_db.lookup_by db "defs" "def_id"
                     (int_cell i)) with
        | [ [ _; _; Duck_db.Text h; _ ] ] -> h
        | _ -> failwith "def row")
      scattered
  in
  let expect = List.fold_left ( + ) 0 scattered in
  check "batch over cache-resident rows exact"
    (let rows =
       die (Duck_db.lookup_many_by db "defs" "hash"
              (List.map (fun h -> Duck_db.Text h) hashes))
     in
     List.fold_left
       (fun acc rs ->
         match rs with
         | [ [ Duck_db.Int id; _; _; _ ] ] ->
             acc + Int64.to_int id
         | _ -> -1)
       0 rows
     = expect);
  check "warm batch order/duplicates/missing"
    (match die (Duck_db.lookup_many_by db "defs" "def_id"
                  [ int_cell 3; int_cell 3999; int_cell 3;
                    int_cell 5000; int_cell 0 ]) with
     | [ [ [ Duck_db.Int 3L; _; _; _ ] ];
         [ [ Duck_db.Int 3999L; _; _; _ ] ];
         [ [ Duck_db.Int 3L; _; _; _ ] ]; [];
         [ [ Duck_db.Int 0L; _; _; _ ] ] ] -> true
     | _ -> false);
  (* ---- retain: cold batch verifies into the cache ---- *)
  let rpath = Filename.concat dir "retain.duck" in
  write_file rpath (read_file path);
  let db = die (Duck_db.load rpath) in
  check "cold batch answers"
    (match die (Duck_db.lookup_many_by db "defs" "def_id"
                  [ int_cell 10; int_cell 2000 ]) with
     | [ [ [ Duck_db.Int 10L; _; _; _ ] ];
         [ [ Duck_db.Int 2000L; _; _; _ ] ] ] -> true
     | _ -> false);
  let rdata = read_file rpath in
  let pos10 = find_sub rdata "def_10" in
  check "retain corruption target located" (pos10 > 0);
  flip_byte rpath (pos10 + 4);
  check "repeat batch answers from retained cache"
    (match die (Duck_db.lookup_many_by db "defs" "def_id"
                  [ int_cell 10; int_cell 2000 ]) with
     | [ [ [ Duck_db.Int 10L; _; _; _ ] ];
         [ [ Duck_db.Int 2000L; _; _; _ ] ] ] -> true
     | _ -> false);
  check "single fetch agrees with retained cache"
    (match die (Duck_db.lookup_by db "defs" "def_id"
                  (int_cell 10)) with
     | [ [ Duck_db.Int 10L; _; _; _ ] ] -> true
     | _ -> false);
  let db = die (Duck_db.load rpath) in
  check "fresh load batch over corrupt sub-chunk errors"
    (is_error (Duck_db.lookup_many_by db "defs" "def_id"
                 [ int_cell 2000; int_cell 10 ]));
  check "fresh load untouched row still answers"
    (match die (Duck_db.lookup_many_by db "defs" "def_id"
                  [ int_cell 2000 ]) with
     | [ [ [ Duck_db.Int 2000L; _; _; _ ] ] ] -> true
     | _ -> false);
  (* ---- partially resident batch ---- *)
  let ppath = Filename.concat dir "partial.duck" in
  write_file ppath (read_file path);
  let db = die (Duck_db.load ppath) in
  ignore (die (Duck_db.lookup_by db "defs" "def_id"
                 (int_cell 100)));
  let pdata = read_file ppath in
  flip_byte ppath (find_sub pdata "def_100" + 4);
  check "resident row in mixed batch answers from cache"
    (match die (Duck_db.lookup_many_by db "defs" "def_id"
                  [ int_cell 100; int_cell 200 ]) with
     | [ [ [ Duck_db.Int 100L; _; _; _ ] ];
         [ [ Duck_db.Int 200L; _; _; _ ] ] ] -> true
     | _ -> false);
  flip_byte ppath (find_sub pdata "def_300" + 4);
  check "non-resident corrupt row fails mixed batch"
    (is_error (Duck_db.lookup_many_by db "defs" "def_id"
                 [ int_cell 100; int_cell 300 ]));
  check "metadata batch unaffected by row corruption"
    (match die (Duck_db.lookup_many_meta_by db "defs" "hash"
                  [ Duck_db.Text "h100"; Duck_db.Text "h300" ])
     with
     | [ [ _ ]; [ _ ] ] -> true
     | _ -> false);
  (* ---- gap sub-chunk still read-not-verified ---- *)
  let gpath = Filename.concat dir "gap.duck" in
  write_file gpath (read_file path);
  let gdata = read_file gpath in
  flip_byte gpath (find_sub gdata "def_50" + 4);
  let db = die (Duck_db.load gpath) in
  check "batch over corrupt gap sub-chunk answers"
    (match die (Duck_db.lookup_many_by db "defs" "def_id"
                  [ int_cell 0; int_cell 100 ]) with
     | [ [ [ Duck_db.Int 0L; _; _; _ ] ];
         [ [ Duck_db.Int 100L; _; _; _ ] ] ] -> true
     | _ -> false);
  check "corrupt gap row errors when touched by batch"
    (is_error (Duck_db.lookup_many_by db "defs" "def_id"
                 [ int_cell 50 ]));
  (* ---- multi-sub-chunk row, cached then corrupted ---- *)
  let spath = Filename.concat dir "span.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "s" [ "id"; "body" ]);
  die (Duck_db.create_index db "s" "id");
  for i = 0 to 199 do
    die (Duck_db.insert db "s"
           [ int_cell i;
             Text (if i = 100 then String.make 3000 'q'
                   else "x") ])
  done;
  die (Duck_db.save db spath);
  let db = die (Duck_db.load spath) in
  ignore (die (Duck_db.lookup_by db "s" "id" (int_cell 100)));
  let sdata = read_file spath in
  flip_byte spath (find_sub sdata (String.make 64 'q') + 10);
  check "multi-sub-chunk resident row batch answers"
    (match die (Duck_db.lookup_many_by db "s" "id"
                  [ int_cell 199; int_cell 100; int_cell 100 ])
     with
     | [ [ [ Duck_db.Int 199L; Text "x" ] ];
         [ [ Duck_db.Int 100L; Text body ] ];
         [ [ Duck_db.Int 100L; Text body2 ] ] ] ->
         String.length body = 3000
         && String.length body2 = 3000
     | _ -> false);
  let db = die (Duck_db.load spath) in
  check "multi-sub-chunk corrupt row fresh batch errors"
    (is_error (Duck_db.lookup_many_by db "s" "id"
                 [ int_cell 100 ]));
  (* ---- large-row 'U' batch duplicates/order ---- *)
  let bpath = Filename.concat dir "big.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "sections" [ "def_id"; "body" ]);
  die (Duck_db.create_index db "sections" "def_id");
  for i = 0 to 99 do
    die (Duck_db.insert db "sections"
           [ int_cell i;
             Text (String.make 3000 (Char.chr (97 + (i mod 26)))) ])
  done;
  die (Duck_db.save db bpath);
  let db = die (Duck_db.load bpath) in
  check "large-row batch duplicates/order/missing"
    (match die (Duck_db.lookup_many_by db "sections" "def_id"
                  [ int_cell 56; int_cell 55; int_cell 56;
                    int_cell 500 ]) with
     | [ [ [ Duck_db.Int 56L; Text b1 ] ];
         [ [ Duck_db.Int 55L; Text b2 ] ];
         [ [ Duck_db.Int 56L; Text b3 ] ]; [] ] ->
         String.length b1 = 3000 && b1 = b3 && b1 <> b2
     | _ -> false);
  (* ---- overlay rows through the array plumbing ---- *)
  die (Duck_db.insert db "sections"
         [ int_cell 1000; Text "new" ]);
  check "batch sees overlay row beside snapshot rows"
    (match die (Duck_db.lookup_many_by db "sections" "def_id"
                  [ int_cell 1000; int_cell 55 ]) with
     | [ [ [ Duck_db.Int 1000L; Text "new" ] ];
         [ [ Duck_db.Int 55L; Text body ] ] ] ->
         String.length body = 3000
     | _ -> false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
