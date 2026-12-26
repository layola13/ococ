(* Phase 218: memory -- point queries must not scale
   with table size.  No-index keyed reads
   (lookup_by / lookup_meta_by / lookup_many_by /
   lookup_many_meta_by, Duck_lookup find_many /
   list_key_hashes, daemon row_get_many) scan snapshot
   segments streamed and retain only matches instead of
   materializing the whole table; opening a plaintext
   file decides sealed-vs-plaintext from the 8-byte
   magic prefix instead of reading the whole file.
   These fixtures pin the semantics the lazy paths must
   keep: hit / absent / duplicate keys in insertion
   order, overlay replace/delete/insert folding, int
   and null keys, non-first key columns, corrupt
   segment anywhere failing the scan, and the table
   staying unmaterialized after keyed reads.
   Synthetic data only. *)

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

let must = function
  | Ok () -> ()
  | Error e -> failwith e.D.message

let diec = function Ok x -> x | Error e -> failwith e.D.message

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck218-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let body = String.make 190 'x'
let key i = Printf.sprintf "k%08d" i

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = tmpdir "main" in
  let path = Filename.concat dir "big.duck" in
  let seed = D.open_db () in
  must (D.create_table_classified seed "t" [ "id"; "body"; "n" ]);
  (* 3000 rows: several 1024-row segments; duplicate key
     at positions 10 and 2500, one null id, int column *)
  for i = 0 to 2999 do
    let id =
      if i = 2500 then D.Text (key 10)
      else if i = 2999 then D.Null
      else D.Text (key i)
    in
    must
      (D.insert_classified seed "t"
         [ id; D.Text body; D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified seed path);
  let db = diec (D.load_classified path) in
  check "snapshot table starts unmaterialized"
    (not (D.table_materialized db "t"));
  (* hit / absent / duplicate, insertion order *)
  let hit = diec (D.lookup_by_classified db "t" "id" (D.Text (key 1500))) in
  check "lookup hit one row"
    (hit = [ [ D.Text (key 1500); D.Text body; D.Int 1500L ] ]);
  check "lookup absent is empty, no fabricated row"
    (diec (D.lookup_by_classified db "t" "id" (D.Text "nope")) = []);
  let dup = diec (D.lookup_by_classified db "t" "id" (D.Text (key 10))) in
  check "lookup duplicate key both rows in order"
    (List.map (fun r -> List.nth r 2) dup = [ D.Int 10L; D.Int 2500L ]);
  check "lookup null key"
    (List.length (diec (D.lookup_by_classified db "t" "id" D.Null)) = 1);
  check "lookup int key non-first column"
    (List.length
       (diec (D.lookup_by_classified db "t" "n" (D.Int 2999L)))
     = 1);
  check "table still unmaterialized after lookups"
    (not (D.table_materialized db "t"));
  (* meta / many / many-meta equivalence *)
  let meta =
    diec (D.lookup_meta_by_classified db "t" "id" (D.Text (key 10)))
  in
  check "lookup_meta duplicate count and cells"
    (List.length meta = 2
     && List.for_all
          (fun (m : D.row_meta) ->
            m.meta_offset = None
            && List.nth m.meta_cells 1 = D.Meta_text_len 190)
          meta);
  let many =
    diec
      (D.lookup_many_by_classified db "t" "id"
         [ D.Text (key 10); D.Text "nope"; D.Text (key 10);
           D.Text (key 2998) ])
  in
  check "lookup_many order/duplicates/absent"
    (List.map List.length many = [ 2; 0; 2; 1 ]);
  let many_meta =
    diec
      (D.lookup_many_meta_by_classified db "t" "id"
         [ D.Text (key 10); D.Text "nope" ])
  in
  check "lookup_many_meta counts"
    (List.map List.length many_meta = [ 2; 0 ]);
  check "table still unmaterialized after batch reads"
    (not (D.table_materialized db "t"));
  (* Duck_lookup streamed paths *)
  let found =
    diec
      (Duck_lookup.find_many db "t" [ "id" ]
         [ [ D.Text (key 10) ]; [ D.Text "nope" ];
           [ D.Text (key 2998) ] ])
  in
  check "find_many first match / absent"
    (match found with
     | [ Some r1; None; Some r3 ] ->
         List.nth r1 2 = D.Int 10L && List.nth r3 2 = D.Int 2998L
     | _ -> false);
  let total_rows, page =
    diec (Duck_lookup.list_key_hashes db "t" [ "id" ] ~offset:2998 ~limit:10)
  in
  check "list_key_hashes total and tail page"
    (total_rows = 3000 && List.length page = 2);
  check "table still unmaterialized after Duck_lookup"
    (not (D.table_materialized db "t"));
  (* fold_rows order + count *)
  let count, first_n =
    diec
      (D.fold_rows_classified db "t" (0, None) (fun (c, first) row ->
           (c + 1, match first with Some _ -> first | None -> Some (List.nth row 2))))
  in
  check "fold_rows count and first row"
    (count = 3000 && first_n = Some (D.Int 0L));
  (* overlay: insert + delete + replace after reload,
     before any materialization *)
  must
    (D.insert_classified db "t"
       [ D.Text "fresh"; D.Text body; D.Int 7777L ]);
  check "overlay inserted row found"
    (List.length
       (diec (D.lookup_by_classified db "t" "id" (D.Text "fresh")))
     = 1);
  (* keyed delete needs a declared index; it lands in
     the overlay without materializing *)
  (match D.create_index db "t" "id" with Ok () -> () | Error e -> failwith e);
  let deleted =
    diec (D.delete_by_key_classified db "t" "id" (D.Text (key 20)))
  in
  check "overlay delete count" (deleted = 1);
  check "overlay deleted row absent"
    (diec (D.lookup_by_classified db "t" "id" (D.Text (key 20))) = []);
  check "fold count folds overlay delete"
    (diec (D.fold_rows_classified db "t" 0 (fun c _ -> c + 1))
     = 3000);
  check "neighbours survive overlay delete"
    (List.length
       (diec (D.lookup_by_classified db "t" "id" (D.Text (key 21))))
     = 1);
  (* equivalence with materialized scan *)
  let all = diec (D.select_all_classified db "t") in
  check "select_all row count after overlay"
    (List.length all = 3000);
  check "lookup equals materialized filter"
    (diec (D.lookup_by_classified db "t" "id" (D.Text (key 10)))
     = List.filter (fun r -> List.nth r 0 = D.Text (key 10)) all);
  (* live table (never saved) keyed reads *)
  let live = D.open_db () in
  must (D.create_table_classified live "u" [ "id"; "v" ]);
  must (D.insert_classified live "u" [ D.Text "a"; D.Int 1L ]);
  must (D.insert_classified live "u" [ D.Text "a"; D.Int 2L ]);
  must (D.insert_classified live "u" [ D.Text "b"; D.Int 3L ]);
  check "live table lookup duplicates in order"
    (List.map (fun r -> List.nth r 1)
       (diec (D.lookup_by_classified live "u" "id" (D.Text "a")))
     = [ D.Int 1L; D.Int 2L ]);
  check "unknown table classified other"
    (match D.lookup_by_classified live "nope" "id" (D.Text "a") with
     | Error e -> D.error_kind_to_string e.kind = "other"
     | Ok _ -> false);
  check "unknown column classified other"
    (match D.lookup_by_classified live "u" "nope" (D.Text "a") with
     | Error e -> D.error_kind_to_string e.kind = "other"
     | Ok _ -> false);
  (* corrupt last segment: even a first-segment hit
     must fail classified corrupt, file untouched *)
  let corrupt_path = Filename.concat dir "corrupt.duck" in
  let seed2 = D.open_db () in
  must (D.create_table_classified seed2 "t" [ "id"; "body" ]);
  for i = 0 to 2999 do
    must
      (D.insert_classified seed2 "t" [ D.Text (key i); D.Text body ])
  done;
  must (D.save_classified seed2 corrupt_path);
  let data =
    let ic = open_in_bin corrupt_path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let damaged = Bytes.of_string data in
  let pos = Bytes.length damaged - 20 in
  Bytes.set damaged pos
    (Char.chr (Char.code (Bytes.get damaged pos) lxor 0xff));
  let oc = open_out_bin corrupt_path in
  output_bytes oc damaged;
  close_out oc;
  let cdb = diec (D.load_classified corrupt_path) in
  check "corrupt segment fails lookup classified corrupt"
    (match D.lookup_by_classified cdb "t" "id" (D.Text (key 0)) with
     | Error e -> D.error_kind_to_string e.kind = "corrupt"
     | Ok _ -> false);
  check "corrupt segment fails fold classified corrupt"
    (match D.fold_rows_classified cdb "t" 0 (fun c _ -> c + 1) with
     | Error e -> D.error_kind_to_string e.kind = "corrupt"
     | Ok _ -> false);
  let after =
    let ic = open_in_bin corrupt_path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  check "corrupt lookup leaves file untouched"
    (after = Bytes.to_string damaged);
  (* sealed-vs-plaintext decision by prefix: plaintext
     file opens as no session, missing file likewise *)
  check "open_session plaintext is None"
    (match Duck_sealed.open_session path with
     | Ok None -> true
     | _ -> false);
  check "open_session missing is None"
    (match
       Duck_sealed.open_session (Filename.concat dir "missing.duck")
     with
     | Ok None -> true
     | _ -> false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
