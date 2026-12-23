(* Phase 43: streaming snapshot save (byte-identical
   format, no DUCKDB8), whole-segment unchanged sync,
   verified-segment cache, and the hash-only
   sync_hashes / list_key_hashes path.  Synthetic data
   only, isolated temp dirs. *)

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

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let def_row i =
  [ Duck_db.Int (Int64.of_int i);
    Duck_db.Text (Printf.sprintf "def_name_%d" i);
    Duck_db.Text (Printf.sprintf "hash%016x" (i * 2654435761 mod 0xffffffff)) ]

let sec_row i =
  [ Duck_db.Int (Int64.of_int i);
    Duck_db.Text (String.make 3000 (Char.chr (33 + (i mod 90)))) ]

let seed path n =
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "defs" [ "def_id"; "name"; "hash" ]);
  die (Duck_db.create_table db "secs" [ "def_id"; "data" ]);
  die (Duck_db.create_table db "empty" [ "id"; "v" ]);
  die (Duck_db.create_index db "defs" "def_id");
  die (Duck_db.create_index db "defs" "hash");
  die (Duck_db.create_index db "secs" "def_id");
  die (Duck_db.create_index db "empty" "id");
  for i = 0 to n - 1 do
    die (Duck_db.insert db "defs" (def_row i))
  done;
  for i = 0 to n - 1 do
    die (Duck_db.insert db "secs" (sec_row i))
  done;
  die (Duck_db.save db path);
  db

let read_all path =
  In_channel.with_open_bin path In_channel.input_all

let () =
  let dir = temp_dir "duck_phase43" in
  let path = Filename.concat dir "db.duck" in
  let n = 3000 in
  ignore (seed path n);
  (* no format change *)
  let bytes = read_all path in
  check "magic still DUCKDB7"
    (String.sub bytes 0 8 = "DUCKDB7\n");
  (* streaming save roundtrip: reload, rows intact, lazy *)
  let db = die (Duck_db.load path) in
  check "defs lazy after load"
    (not (Duck_db.table_materialized db "defs"));
  let rows = die (Duck_db.select_all db "defs") in
  check "defs roundtrip count" (List.length rows = n);
  check "defs roundtrip first/last"
    (List.hd rows = def_row 0
     && List.nth rows (n - 1) = def_row (n - 1));
  (* save again from the materialized db: snapshot rewrite
     through the streaming path, reload equal *)
  die (Duck_db.save db path);
  let db = die (Duck_db.load path) in
  let defs = List.init n def_row in
  let secs = List.init n sec_row in
  (* whole-segment unchanged sync (packed defs) *)
  let cs = die (Duck_db.sync_rows db "defs" "def_id" defs) in
  check "sync defs unchanged whole-segment"
    (cs.unchanged_count = n && cs.added_keys = []
     && cs.modified_keys = [] && cs.deleted_keys = []);
  check "sync defs repeat (segment cache)"
    ((die (Duck_db.sync_rows db "defs" "def_id" defs)).unchanged_count
     = n);
  check "sync defs does not materialize"
    (not (Duck_db.table_materialized db "defs"));
  (* one modified row: falls through to merge-join *)
  let cand =
    List.mapi
      (fun i r ->
        if i = 42 then
          [ Duck_db.Int 42L; Duck_db.Text "renamed";
            Duck_db.Text "hash0000000000000000" ]
        else r)
      defs
  in
  let cs = die (Duck_db.sync_rows db "defs" "def_id" cand) in
  check "sync defs one modified"
    (cs.unchanged_count = n - 1
     && cs.modified_keys = [ Duck_db.Int 42L ]
     && cs.added_keys = [] && cs.deleted_keys = []);
  (* after the write, sync against the new state is clean;
     segment/hash caches must not serve the old snapshot *)
  let cs = die (Duck_db.sync_rows db "defs" "def_id" cand) in
  check "sync defs unchanged after modify"
    (cs.unchanged_count = n);
  (* added + deleted *)
  let cand2 =
    List.filter (fun r -> List.hd r <> Duck_db.Int 7L) cand
    @ [ def_row 99999 ]
  in
  let cs = die (Duck_db.sync_rows db "defs" "def_id" cand2) in
  check "sync defs added+deleted"
    (cs.added_keys = [ Duck_db.Int 99999L ]
     && cs.deleted_keys = [ Duck_db.Int 7L ]
     && cs.unchanged_count = n - 1);
  (* unsorted candidates still merge correctly *)
  let cs =
    die (Duck_db.sync_rows db "defs" "def_id" (List.rev cand2))
  in
  check "sync defs unsorted unchanged" (cs.unchanged_count = n);
  (* duplicate candidate still errors *)
  check "sync defs duplicate candidate errors"
    (is_error
       (Duck_db.sync_rows db "defs" "def_id"
          [ def_row 1; def_row 1 ]));
  (* large-row ('U') table sync unchanged via merge *)
  let cs = die (Duck_db.sync_rows db "secs" "def_id" secs) in
  check "sync secs unchanged" (cs.unchanged_count = n);
  (* ---- hash-only path ---- *)
  die (Duck_db.save db path);
  let db = die (Duck_db.load path) in
  let pairs =
    List.map
      (fun r -> (List.hd r, Duck_db.sync_row_hash db r))
      cand2
  in
  let cs = die (Duck_db.sync_hashes db "defs" "def_id" pairs) in
  check "sync_hashes defs unchanged (cold build)"
    (cs.unchanged_count = n && cs.added_keys = []
     && cs.modified_keys = [] && cs.deleted_keys = []);
  let cs = die (Duck_db.sync_hashes db "defs" "def_id" pairs) in
  check "sync_hashes defs unchanged (cached)"
    (cs.unchanged_count = n);
  check "sync_hashes does not materialize"
    (not (Duck_db.table_materialized db "defs"));
  (* list_key_hashes agrees with sync_row_hash *)
  let listed = die (Duck_db.list_key_hashes db "defs" "def_id") in
  check "list_key_hashes count" (List.length listed = n);
  check "list_key_hashes sorted by key"
    (fst (List.hd listed) = Duck_db.Int 0L);
  check "list_key_hashes values match sync_row_hash"
    (List.for_all2
       (fun (k1, h1) (k2, h2) -> k1 = k2 && h1 = h2)
       listed
       (List.sort
          (fun (a, _) (b, _) ->
            match (a, b) with
            | Duck_db.Int x, Duck_db.Int y -> Int64.compare x y
            | _ -> 0)
          pairs));
  (* modified / added / deleted classification, no writes *)
  let pairs2 =
    List.map
      (fun (k, h) ->
        if k = Duck_db.Int 10L then (k, Int64.succ h) else (k, h))
      (List.filter (fun (k, _) -> k <> Duck_db.Int 11L) pairs)
    @ [ (Duck_db.Int 88888L, 12345L) ]
  in
  let cs = die (Duck_db.sync_hashes db "defs" "def_id" pairs2) in
  check "sync_hashes modified+added+deleted"
    (cs.modified_keys = [ Duck_db.Int 10L ]
     && cs.added_keys = [ Duck_db.Int 88888L ]
     && cs.deleted_keys = [ Duck_db.Int 11L ]
     && cs.unchanged_count = n - 2);
  (* nothing was written by sync_hashes *)
  let cs = die (Duck_db.sync_hashes db "defs" "def_id" pairs) in
  check "sync_hashes writes nothing" (cs.unchanged_count = n);
  (* unsorted pairs *)
  let cs =
    die (Duck_db.sync_hashes db "defs" "def_id" (List.rev pairs))
  in
  check "sync_hashes unsorted unchanged" (cs.unchanged_count = n);
  (* duplicate candidate key errors *)
  check "sync_hashes duplicate candidate errors"
    (is_error
       (Duck_db.sync_hashes db "defs" "def_id"
          [ (Duck_db.Int 1L, 1L); (Duck_db.Int 1L, 2L) ]));
  (* unknown table / column / missing index *)
  check "sync_hashes unknown table errors"
    (is_error (Duck_db.sync_hashes db "nope" "def_id" []));
  check "sync_hashes unknown column errors"
    (is_error (Duck_db.sync_hashes db "defs" "nope" []));
  check "list_key_hashes unknown table errors"
    (is_error (Duck_db.list_key_hashes db "nope" "def_id"));
  (* hash path on the large-row table *)
  let sec_pairs =
    List.map
      (fun r -> (List.hd r, Duck_db.sync_row_hash db r))
      secs
  in
  let cs = die (Duck_db.sync_hashes db "secs" "def_id" sec_pairs) in
  check "sync_hashes secs unchanged" (cs.unchanged_count = n);
  (* empty table *)
  let cs = die (Duck_db.sync_hashes db "empty" "id" []) in
  check "sync_hashes empty table" (cs.unchanged_count = 0);
  check "list_key_hashes empty table"
    (die (Duck_db.list_key_hashes db "empty" "id") = []);
  (* cache invalidation: mutate + save (snapshot rewrite),
     then hash check must see the new row *)
  ignore
    (die
       (Duck_db.update_many_by_key db "defs" "def_id"
       [ (Duck_db.Int 5L,
          fun _ ->
            [ Duck_db.Int 5L; Duck_db.Text "changed";
              Duck_db.Text "hash1111111111111111" ]) ]));
  die (Duck_db.save db path);
  let cs = die (Duck_db.sync_hashes db "defs" "def_id" pairs) in
  check "sync_hashes sees mutation after save"
    (cs.modified_keys = [ Duck_db.Int 5L ]
     && cs.unchanged_count = n - 1);
  (* duplicate existing keys: sync_hashes errors *)
  let path2 = Filename.concat dir "dup.duck" in
  let db2 = Duck_db.open_db () in
  die (Duck_db.create_table db2 "t" [ "id"; "v" ]);
  die (Duck_db.create_index db2 "t" "id");
  die (Duck_db.insert db2 "t" [ Duck_db.Int 1L; Duck_db.Text "a" ]);
  die (Duck_db.insert db2 "t" [ Duck_db.Int 1L; Duck_db.Text "b" ]);
  die (Duck_db.save db2 path2);
  let db2 = die (Duck_db.load path2) in
  check "sync_hashes duplicate existing errors"
    (is_error
       (Duck_db.sync_hashes db2 "t" "id" [ (Duck_db.Int 1L, 0L) ]));
  (* wide-entry packed fallback: avg row small but one
     entry's metadata exceeds the u8 table, so the table
     must keep checksums and fall back to 'U' correctly *)
  let path3 = Filename.concat dir "wide.duck" in
  let db3 = Duck_db.open_db () in
  die (Duck_db.create_table db3 "w" [ "id"; "a"; "b" ]);
  die (Duck_db.create_index db3 "w" "id");
  for i = 0 to 1999 do
    die
      (Duck_db.insert db3 "w"
         [ Duck_db.Int (Int64.of_int i);
           Duck_db.Text (String.make 200 'x');
           Duck_db.Text (String.make 200 'y') ])
  done;
  die (Duck_db.save db3 path3);
  let db3 = die (Duck_db.load path3) in
  let got =
    die (Duck_db.lookup_by db3 "w" "id" (Duck_db.Int 1234L))
  in
  check "wide-entry fallback lookup"
    (match got with
     | [ [ Duck_db.Int 1234L; Duck_db.Text a; Duck_db.Text b ] ] ->
         String.length a = 200 && String.length b = 200
     | _ -> false);
  let wrows =
    List.init 2000 (fun i ->
        [ Duck_db.Int (Int64.of_int i);
          Duck_db.Text (String.make 200 'x');
          Duck_db.Text (String.make 200 'y') ])
  in
  let cs = die (Duck_db.sync_rows db3 "w" "id" wrows) in
  check "wide-entry sync unchanged" (cs.unchanged_count = 2000);
  let wpairs =
    List.map
      (fun r -> (List.hd r, Duck_db.sync_row_hash db3 r))
      wrows
  in
  let cs = die (Duck_db.sync_hashes db3 "w" "id" wpairs) in
  check "wide-entry sync_hashes unchanged"
    (cs.unchanged_count = 2000);
  (* corruption: flip a byte inside a packed segment;
     sync must error, not answer unchanged *)
  let path4 = Filename.concat dir "corrupt.duck" in
  ignore (seed path4 2000);
  let data = Bytes.of_string (read_all path4) in
  (* find a def_name payload byte and flip it *)
  let needle = "def_name_100" in
  let rec find i =
    if i + String.length needle > Bytes.length data then -1
    else if Bytes.sub_string data i (String.length needle) = needle
    then i
    else find (i + 1)
  in
  let at = find 0 in
  check "corruption fixture located" (at > 0);
  Bytes.set data (at + 3)
    (Char.chr (Char.code (Bytes.get data (at + 3)) lxor 0xff));
  Out_channel.with_open_bin path4 (fun oc ->
      Out_channel.output_bytes oc data);
  let db4 = die (Duck_db.load path4) in
  let cand4 = List.init 2000 def_row in
  check "corrupt segment sync errors"
    (is_error (Duck_db.sync_rows db4 "defs" "def_id" cand4));
  check "corrupt segment sync_hashes errors"
    (is_error
       (Duck_db.sync_hashes db4 "defs" "def_id"
          (List.map
             (fun r -> (List.hd r, Duck_db.sync_row_hash db4 r))
             cand4)));
  (* full-width packed Int delta (min_int..max_int in one
     block): exact-size index build must encode the
     sign-bit zigzag varint, not crash *)
  let path5 = Filename.concat dir "extreme.duck" in
  let db5 = Duck_db.open_db () in
  die (Duck_db.create_table db5 "e" [ "id"; "v" ]);
  die (Duck_db.create_index db5 "e" "id");
  List.iter
    (fun k ->
      die
        (Duck_db.insert db5 "e"
           [ Duck_db.Int k; Duck_db.Text "x" ]))
    [ Int64.min_int; -4611686018427387904L; 0L;
      4611686018427387904L; Int64.max_int ];
  die (Duck_db.save db5 path5);
  let db5 = die (Duck_db.load path5) in
  check "extreme packed keys lookup"
    (List.for_all
       (fun k ->
         match die (Duck_db.lookup_by db5 "e" "id" (Duck_db.Int k)) with
         | [ [ Duck_db.Int k'; Duck_db.Text "x" ] ] -> k' = k
         | _ -> false)
       [ Int64.min_int; 0L; Int64.max_int ]);
  let erows =
    List.map
      (fun k -> [ Duck_db.Int k; Duck_db.Text "x" ])
      [ Int64.min_int; -4611686018427387904L; 0L;
        4611686018427387904L; Int64.max_int ]
  in
  check "extreme packed sync unchanged"
    ((die (Duck_db.sync_rows db5 "e" "id" erows)).unchanged_count
     = 5);
  check "extreme packed sync_hashes unchanged"
    ((die
        (Duck_db.sync_hashes db5 "e" "id"
           (List.map
              (fun r -> (List.hd r, Duck_db.sync_row_hash db5 r))
              erows)))
       .unchanged_count
     = 5);
  Printf.printf "phase43: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
