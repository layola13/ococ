(* Phase 41: batch pipeline allocation.  The batch path
   now runs on parallel int arrays end to end (counting-
   sort probe buckets, packed-int fetch order, single-
   entry results stored straight into the result array,
   multi-entry keys through slot arrays), row parsing
   builds the cell list forward, and compact Int probe
   compares decode through a native int.  Packed Int
   key/metadata deltas wider than 35 bits (a block
   spanning a huge key range) now decode full-width;
   they were previously rejected as varint overflow
   through the probe.  No format
   change (DUCKDB7 as phase 39/40).  Semantics must be
   identical: per-key entry order, duplicate keys,
   missing keys, multi-entry keys (including a duplicate
   span crossing index blocks), overlay/live rows, Int
   key extremes, and corruption failing the whole batch.
   Synthetic data only, isolated temp dirs. *)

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
  let dir = temp_dir "duck_phase41" in
  (* ---- multi-entry keys, packed segment ---- *)
  let path = Filename.concat dir "multi.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "t" [ "k"; "v" ]);
  die (Duck_db.create_index db "t" "k");
  (* k=7 has 2000 rows (duplicate span crosses index
     blocks, exercising the per-key fallback), k=8 three
     rows interleaved, k=9 one row *)
  for i = 0 to 1999 do
    die (Duck_db.insert db "t" [ int_cell 7; int_cell i ]);
    if i < 3 then
      die (Duck_db.insert db "t"
             [ int_cell 8; Text ("eight" ^ string_of_int i) ])
  done;
  die (Duck_db.insert db "t" [ int_cell 9; Text "nine" ]);
  die (Duck_db.save db path);
  check "saved file still DUCKDB7 (no format change)"
    (String.sub (read_file path) 0 8 = "DUCKDB7\n");
  let db = die (Duck_db.load path) in
  check "multi-entry batch order/counts/missing/duplicates"
    (match die (Duck_db.lookup_many_by db "t" "k"
                  [ int_cell 8; int_cell 9; int_cell 7;
                    int_cell 8; int_cell 404 ]) with
     | [ eights; [ [ Duck_db.Int 9L; Text "nine" ] ];
         sevens; eights2; [] ] ->
         eights
         = [ [ Duck_db.Int 8L; Text "eight0" ];
             [ Duck_db.Int 8L; Text "eight1" ];
             [ Duck_db.Int 8L; Text "eight2" ] ]
         && eights2 = eights
         && List.length sevens = 2000
         && List.hd sevens = [ Duck_db.Int 7L; Duck_db.Int 0L ]
         && List.nth sevens 1999
            = [ Duck_db.Int 7L; Duck_db.Int 1999L ]
         && List.fold_left
              (fun acc row ->
                match row with
                | [ _; Duck_db.Int v ] -> acc + Int64.to_int v
                | _ -> -1)
              0 sevens
            = 1999 * 2000 / 2
     | _ -> false);
  check "multi-entry metadata batch counts"
    (match die (Duck_db.lookup_many_meta_by db "t" "k"
                  [ int_cell 7; int_cell 9; int_cell 404 ]) with
     | [ sevens; [ _ ]; [] ] -> List.length sevens = 2000
     | _ -> false);
  check "empty batch answers empty"
    (die (Duck_db.lookup_many_by db "t" "k" []) = []
     && die (Duck_db.lookup_many_meta_by db "t" "k" []) = []);
  check "all-missing batch answers empty lists"
    (die (Duck_db.lookup_many_by db "t" "k"
            [ int_cell 1000; int_cell 2000 ])
     = [ []; [] ]);
  (* ---- large batch exactness (counting-sort buckets) ---- *)
  let bpath = Filename.concat dir "batch.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "defs"
         [ "def_id"; "name"; "hash"; "sig_hash" ]);
  die (Duck_db.create_index db "defs" "def_id");
  die (Duck_db.create_index db "defs" "hash");
  let n_defs = 8000 in
  for i = 0 to n_defs - 1 do
    die (Duck_db.insert db "defs"
           [ int_cell i;
             Text ("def_" ^ string_of_int i);
             Text ("h" ^ string_of_int i);
             Text ("s" ^ string_of_int i) ])
  done;
  die (Duck_db.save db bpath);
  let db = die (Duck_db.load bpath) in
  let keys =
    List.init 5000 (fun i -> (i * 2654435761 + 97) mod n_defs)
  in
  check "5000-key batch by hash exact"
    (let rows =
       die (Duck_db.lookup_many_by db "defs" "hash"
              (List.map
                 (fun i -> Duck_db.Text ("h" ^ string_of_int i))
                 keys))
     in
     List.map
       (function
         | [ [ Duck_db.Int id; _; _; _ ] ] -> Int64.to_int id
         | _ -> -1)
       rows
     = keys);
  check "sorted and reverse-order batches exact"
    (let sorted = List.init 2000 (fun i -> i * 3) in
     let ids_of rows =
       List.map
         (function
           | [ [ Duck_db.Int id; _; _; _ ] ] -> Int64.to_int id
           | _ -> -1)
         rows
     in
     ids_of
       (die (Duck_db.lookup_many_by db "defs" "def_id"
               (List.map int_cell sorted)))
     = sorted
     && ids_of
          (die (Duck_db.lookup_many_by db "defs" "def_id"
                  (List.map int_cell (List.rev sorted))))
        = List.rev sorted);
  check "5000-key batch by def_id exact"
    (let rows =
       die (Duck_db.lookup_many_by db "defs" "def_id"
              (List.map int_cell keys))
     in
     List.map
       (function
         | [ [ Duck_db.Int id; _; _; _ ] ] -> Int64.to_int id
         | _ -> -1)
       rows
     = keys);
  (* ---- Int key extremes (native compare boundaries) ---- *)
  let epath = Filename.concat dir "extreme.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "e" [ "k"; "v" ]);
  die (Duck_db.create_index db "e" "k");
  let extremes =
    [ Int64.min_int; -4611686018427387905L;
      -4611686018427387904L; -72057594037927936L;
      -8388608L; -129L; -128L; -1L; 0L; 1L; 127L; 128L;
      8388607L; 72057594037927935L; 4611686018427387903L;
      4611686018427387904L; Int64.max_int ]
  in
  List.iteri
    (fun i k ->
      die (Duck_db.insert db "e"
             [ Duck_db.Int k; int_cell i ]))
    extremes;
  (* filler so probes binary-search, not just scan *)
  for i = 0 to 1999 do
    die (Duck_db.insert db "e"
           [ int_cell (100000 + i); int_cell (-i) ])
  done;
  die (Duck_db.save db epath);
  let db = die (Duck_db.load epath) in
  check "int extreme keys batch exact"
    (let rows =
       die (Duck_db.lookup_many_by db "e" "k"
              (List.map (fun k -> Duck_db.Int k) extremes))
     in
     List.mapi
       (fun i row ->
         row = [ [ Duck_db.Int (List.nth extremes i);
                   int_cell i ] ])
       rows
     |> List.for_all (fun x -> x));
  check "int extreme keys single exact"
    (List.mapi
       (fun i k ->
         die (Duck_db.lookup_by db "e" "k" (Duck_db.Int k))
         = [ [ Duck_db.Int k; int_cell i ] ])
       extremes
     |> List.for_all (fun x -> x));
  check "int keys near extremes miss cleanly"
    (die (Duck_db.lookup_many_by db "e" "k"
            [ Duck_db.Int 4611686018427387905L;
              Duck_db.Int (-4611686018427387906L);
              Duck_db.Int 2L ])
     = [ []; []; [] ]);
  (* ---- wide row forward parse (40 columns, mixed) ---- *)
  let wpath = Filename.concat dir "wide.duck" in
  let db = Duck_db.open_db () in
  let cols = List.init 40 (fun i -> "c" ^ string_of_int i) in
  die (Duck_db.create_table db "w" cols);
  die (Duck_db.create_index db "w" "c0");
  let wide_row i =
    List.init 40 (fun j ->
        if j = 0 then int_cell i
        else if j mod 3 = 0 then Duck_db.Null
        else if j mod 3 = 1 then
          Duck_db.Int (Int64.mul (Int64.of_int i)
                         (Int64.of_int (j * 1000000007)))
        else Text ("w" ^ string_of_int i ^ "_" ^ string_of_int j))
  in
  for i = 0 to 99 do
    die (Duck_db.insert db "w" (wide_row i))
  done;
  die (Duck_db.save db wpath);
  let db = die (Duck_db.load wpath) in
  check "wide row batch exact"
    (die (Duck_db.lookup_many_by db "w" "c0"
            [ int_cell 42; int_cell 0; int_cell 99 ])
     = [ [ wide_row 42 ]; [ wide_row 0 ]; [ wide_row 99 ] ]);
  check "wide row single exact"
    (die (Duck_db.lookup_by db "w" "c0" (int_cell 7))
     = [ wide_row 7 ]);
  (* ---- large-row 'U' multi-entry + corruption ---- *)
  let upath = Filename.concat dir "big.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "sections" [ "def_id"; "body" ]);
  die (Duck_db.create_index db "sections" "def_id");
  for i = 0 to 99 do
    die (Duck_db.insert db "sections"
           [ int_cell (i mod 10);
             Text (String.make 3000 (Char.chr (97 + i))) ])
  done;
  die (Duck_db.save db upath);
  let db = die (Duck_db.load upath) in
  check "large-row multi-entry batch order"
    (match die (Duck_db.lookup_many_by db "sections" "def_id"
                  [ int_cell 3; int_cell 55 ]) with
     | [ rows; [] ] ->
         List.length rows = 10
         && List.for_all
              (function
                | [ Duck_db.Int 3L; Text body ] ->
                    String.length body = 3000
                | _ -> false)
              rows
         && (match List.hd rows with
             | [ _; Text body ] -> body.[0] = Char.chr 100
             | _ -> false)
     | _ -> false);
  let udata = read_file upath in
  flip_byte upath (find_sub udata (String.make 64 'd') + 10);
  let db = die (Duck_db.load upath) in
  check "corrupt large row fails whole batch"
    (is_error (Duck_db.lookup_many_by db "sections" "def_id"
                 [ int_cell 0; int_cell 3 ]));
  check "metadata batch unaffected by large-row corruption"
    (match die (Duck_db.lookup_many_meta_by db "sections"
                  "def_id" [ int_cell 3 ]) with
     | [ metas ] -> List.length metas = 10
     | _ -> false);
  (* ---- live table (no snapshot) multi-entry batch ---- *)
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "live" [ "k"; "v" ]);
  die (Duck_db.create_index db "live" "k");
  die (Duck_db.insert db "live" [ int_cell 1; Text "a" ]);
  die (Duck_db.insert db "live" [ int_cell 1; Text "b" ]);
  die (Duck_db.insert db "live" [ int_cell 2; Text "c" ]);
  check "live multi-entry batch exact"
    (die (Duck_db.lookup_many_by db "live" "k"
            [ int_cell 1; int_cell 3; int_cell 2 ])
     = [ [ [ int_cell 1; Text "a" ]; [ int_cell 1; Text "b" ] ];
         [];
         [ [ int_cell 2; Text "c" ] ] ]);
  (* ---- overlay multi-entry beside snapshot rows ---- *)
  let db = die (Duck_db.load path) in
  die (Duck_db.insert db "t" [ int_cell 9; Text "nine2" ]);
  die (Duck_db.insert db "t" [ int_cell 10; Text "ten" ]);
  check "overlay rows join multi-entry batch"
    (match die (Duck_db.lookup_many_by db "t" "k"
                  [ int_cell 9; int_cell 10; int_cell 8 ]) with
     | [ nines; [ [ Duck_db.Int 10L; Text "ten" ] ];
         eights ] ->
         List.length nines = 2 && List.length eights = 3
     | _ -> false);
  (* ---- text keys with long common prefix (estimate) ---- *)
  let tpath = Filename.concat dir "text.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "tk" [ "k"; "v" ]);
  die (Duck_db.create_index db "tk" "k");
  for i = 0 to 3999 do
    die (Duck_db.insert db "tk"
           [ Text (Printf.sprintf "common-prefix-%06d" i);
             int_cell i ])
  done;
  die (Duck_db.save db tpath);
  let db = die (Duck_db.load tpath) in
  check "common-prefix text batch exact"
    (let want = [ 0; 1; 1999; 2000; 3999; 1234 ] in
     let rows =
       die (Duck_db.lookup_many_by db "tk" "k"
              (List.map
                 (fun i ->
                   Duck_db.Text
                     (Printf.sprintf "common-prefix-%06d" i))
                 want))
     in
     List.map
       (function
         | [ [ _; Duck_db.Int v ] ] -> Int64.to_int v
         | _ -> -1)
       rows
     = want);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
