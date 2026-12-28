(* Phase 86: keyed write / sync-path classified errors.

   Phase 85 classified the generic query paths and left
   the keyed write paths (update_by_key / delete_by_key
   and batch twins), the change-detection paths
   (sync_rows / upsert_changed_rows / sync_hashes /
   list_key_hashes) and journal B/E-frame replay as bare
   strings.  Worse, B/E replay re-raised the keyed
   failure's message as [Corrupt], giving
   "corrupt db file: corrupt db file: ..." on load and
   misclassifying shape/io failures as corrupt; the
   existing-hash path did the same to index-cache
   failures.

   This phase adds [_classified] twins for those entries
   (kind at the raise site, historical message verbatim;
   string forms are wrappers) and passes the
   classification through journal replay and the
   existing-hash index-cache build.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase86.exe
     _build/default/test/test_duck_phase86.exe *)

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

let find_sub data needle =
  let n = String.length data and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub data i m = needle then Some i
    else go (i + 1)
  in
  go 0

let find_last data needle =
  let n = String.length data and m = String.length needle in
  let rec go i acc =
    if i + m > n then acc
    else go (i + 1) (if String.sub data i m = needle then Some i else acc)
  in
  go 0 None

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let kind_of = function
  | Error (e : Duck_db.classified_error) -> Some e.kind
  | Ok _ -> None

let msg_of = function
  | Error (e : Duck_db.classified_error) -> Some e.message
  | Ok _ -> None

let same_msg classified string_result =
  match (msg_of classified, string_result) with
  | Some m, Error s -> m = s
  | _ -> false

let single_prefix = function
  | Some m ->
      find_sub m "corrupt db file: corrupt db file:" = None
  | None -> false

let seed path =
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "defs" [ "id"; "body" ]);
  die (Duck_db.create_index db "defs" "id");
  die (Duck_db.create_table db "names" [ "name"; "body" ]);
  die (Duck_db.create_index db "names" "name");
  for i = 1 to 200 do
    die
      (Duck_db.insert db "defs"
         [ Duck_db.Int (Int64.of_int i);
           Duck_db.Text (Printf.sprintf "body%05d" i) ]);
    die
      (Duck_db.insert db "names"
         [ Duck_db.Text (Printf.sprintf "k%05d" i);
           Duck_db.Text (Printf.sprintf "nbody%05d" i) ])
  done;
  die (Duck_db.save db path)

let candidates db =
  die (Duck_db.select_all db "defs")

let () =
  let dir = temp_dir "duck_phase86" in
  let at name = Filename.concat dir name in
  let clean = at "clean.duck" in
  seed clean;
  let clean_data = read_file clean in

  (* ---- success: classified = string results ---- *)
  let db = die (Duck_db.load clean) in
  check "update_by_key_classified ok"
    (Duck_db.update_by_key_classified db "defs" "id" (Duck_db.Int 42L)
       (fun _ -> [ Duck_db.Int 42L; Duck_db.Text "changed" ])
     = Ok 1
    && match
         Duck_db.lookup_by db "defs" "id" (Duck_db.Int 42L)
       with
       | Ok [ [ _; Duck_db.Text "changed" ] ] -> true
       | _ -> false);
  check "delete_by_key_classified ok"
    (Duck_db.delete_by_key_classified db "defs" "id" (Duck_db.Int 42L)
     = Ok 1);
  check "update_many_by_key_classified ok"
    (Duck_db.update_many_by_key_classified db "defs" "id"
       [ (Duck_db.Int 1L, fun r -> r);
         (Duck_db.Int 2L, fun r -> r) ]
     = Ok 2);
  check "delete_many_by_key_classified ok"
    (Duck_db.delete_many_by_key_classified db "defs" "id"
       [ Duck_db.Int 1L; Duck_db.Int 2L ]
     = Ok 2);
  let db = die (Duck_db.load clean) in
  let cand = candidates db in
  check "sync_rows_classified ok unchanged"
    (match Duck_db.sync_rows_classified db "defs" "id" cand with
     | Ok cs ->
         cs.Duck_db.unchanged_count = 200
         && cs.added_keys = [] && cs.modified_keys = []
         && cs.deleted_keys = []
     | Error _ -> false);
  check "upsert_changed_rows_classified ok"
    (match
       Duck_db.upsert_changed_rows_classified db "defs" "id"
         [ [ Duck_db.Int 42L; Duck_db.Text "upserted" ] ]
     with
     | Ok cs -> cs.Duck_db.modified_keys = [ Duck_db.Int 42L ]
     | Error _ -> false);
  let db = die (Duck_db.load clean) in
  check "list_key_hashes_classified ok = string"
    (match
       ( Duck_db.list_key_hashes_classified db "defs" "id",
         Duck_db.list_key_hashes db "defs" "id" )
     with
     | Ok a, Ok b -> a = b && List.length a = 200
     | _ -> false);
  check "sync_hashes_classified ok unchanged"
    (match Duck_db.list_key_hashes db "defs" "id" with
     | Ok pairs -> (
         match Duck_db.sync_hashes_classified db "defs" "id" pairs with
         | Ok cs -> cs.Duck_db.unchanged_count = 200
         | Error _ -> false)
     | Error _ -> false);

  (* ---- other: caller-shape refusals ---- *)
  let db = die (Duck_db.load clean) in
  let r =
    Duck_db.update_by_key_classified db "nope" "id" (Duck_db.Int 1L)
      (fun r -> r)
  in
  check "no table update_by_key = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.update_by_key db "nope" "id" (Duck_db.Int 1L)
            (fun r -> r)));
  let r =
    Duck_db.update_by_key_classified db "defs" "nope" (Duck_db.Int 1L)
      (fun r -> r)
  in
  check "no column update_by_key = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.update_by_key db "defs" "nope" (Duck_db.Int 1L)
            (fun r -> r)));
  let r =
    Duck_db.update_by_key_classified db "defs" "body"
      (Duck_db.Text "body00042") (fun r -> r)
  in
  check "no declared index update_by_key = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.update_by_key db "defs" "body"
            (Duck_db.Text "body00042") (fun r -> r)));
  let r =
    Duck_db.update_by_key_classified db "defs" "id" (Duck_db.Int 999L)
      (fun r -> r)
  in
  check "no row update_by_key = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.update_by_key db "defs" "id" (Duck_db.Int 999L)
            (fun r -> r)));
  let r =
    Duck_db.delete_many_by_key_classified db "defs" "id"
      [ Duck_db.Int 1L; Duck_db.Int 1L ]
  in
  check "duplicate key delete_many = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.delete_many_by_key db "defs" "id"
            [ Duck_db.Int 1L; Duck_db.Int 1L ]));
  let r =
    Duck_db.update_by_key_classified db "defs" "id" (Duck_db.Int 42L)
      (fun _ -> [ Duck_db.Int 42L ])
  in
  check "column count mismatch update_by_key = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.update_by_key db "defs" "id" (Duck_db.Int 42L)
            (fun _ -> [ Duck_db.Int 42L ])));
  let r = Duck_db.sync_rows_classified db "nope" "id" [] in
  check "no table sync_rows = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r (Duck_db.sync_rows db "nope" "id" []));
  let r = Duck_db.sync_rows_classified db "defs" "body" [] in
  check "no declared index sync_rows = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r (Duck_db.sync_rows db "defs" "body" []));
  let dup =
    [ [ Duck_db.Int 1L; Duck_db.Text "a" ];
      [ Duck_db.Int 1L; Duck_db.Text "b" ] ]
  in
  let r = Duck_db.sync_rows_classified db "defs" "id" dup in
  check "duplicate candidate sync_rows = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r (Duck_db.sync_rows db "defs" "id" dup));
  let r =
    Duck_db.upsert_changed_rows_classified db "defs" "id"
      [ [ Duck_db.Int 1L ] ]
  in
  check "column count mismatch upsert = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.upsert_changed_rows db "defs" "id"
            [ [ Duck_db.Int 1L ] ]));
  let r = Duck_db.list_key_hashes_classified db "nope" "id" in
  check "no table list_key_hashes = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r (Duck_db.list_key_hashes db "nope" "id"));
  let r =
    Duck_db.sync_hashes_classified db "defs" "id"
      [ (Duck_db.Int 1L, 0L); (Duck_db.Int 1L, 0L) ]
  in
  check "duplicate candidate sync_hashes = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.sync_hashes db "defs" "id"
            [ (Duck_db.Int 1L, 0L); (Duck_db.Int 1L, 0L) ]));

  (* ---- corrupt: segment row byte ---- *)
  (match find_sub clean_data "body00042" with
   | None -> check "corrupt fixture locates row" false
   | Some pos ->
       let p = at "corrupt_row.duck" in
       write_file p (flip clean_data (pos + 9));
       let db = die (Duck_db.load p) in
       let r =
         Duck_db.update_by_key_classified db "defs" "id"
           (Duck_db.Int 42L) (fun r -> r)
       in
       check "corrupt row update_by_key = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r
              (Duck_db.update_by_key db "defs" "id" (Duck_db.Int 42L)
                 (fun r -> r)));
       let r =
         Duck_db.delete_by_key_classified db "defs" "id"
           (Duck_db.Int 42L)
       in
       check "corrupt row delete_by_key = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r
              (Duck_db.delete_by_key db "defs" "id" (Duck_db.Int 42L)));
       let db = die (Duck_db.load p) in
       let r = Duck_db.list_key_hashes_classified db "defs" "id" in
       check "corrupt segment list_key_hashes = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r (Duck_db.list_key_hashes db "defs" "id"));
       let r = Duck_db.sync_hashes_classified db "defs" "id" [] in
       check "corrupt segment sync_hashes = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r (Duck_db.sync_hashes db "defs" "id" []));
       let db = die (Duck_db.load p) in
       let cand =
         [ [ Duck_db.Int 42L; Duck_db.Text "body00042" ] ]
       in
       let r = Duck_db.sync_rows_classified db "defs" "id" cand in
       check "corrupt segment sync_rows = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r (Duck_db.sync_rows db "defs" "id" cand));
       let r =
         Duck_db.upsert_changed_rows_classified db "defs" "id" cand
       in
       check "corrupt segment upsert = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && same_msg r
              (Duck_db.upsert_changed_rows db "defs" "id" cand)));

  (* ---- corrupt: index block (index-cache passthrough,
     single prefix) ---- *)
  (match find_last clean_data "k00042" with
   | None -> check "corrupt fixture locates index key" false
   | Some pos ->
       let p = at "corrupt_block.duck" in
       write_file p (flip clean_data (pos + 6));
       let db = die (Duck_db.load p) in
       let r =
         Duck_db.update_by_key_classified db "names" "name"
           (Duck_db.Text "k00042") (fun r -> r)
       in
       check "corrupt index block update_by_key = corrupt"
         (kind_of r = Some Duck_db.Corrupt_file
         && single_prefix (msg_of r)
         && same_msg r
              (Duck_db.update_by_key db "names" "name"
                 (Duck_db.Text "k00042") (fun r -> r)));
       (* overlay insert forces the index-cache build, which
          verifies every block (the clean streamed path
          hashes entries without block checksums) *)
       let db = die (Duck_db.load p) in
       ignore
         (die
            (Duck_db.insert db "names"
               [ Duck_db.Text "k99999"; Duck_db.Text "x" ]));
       let r = Duck_db.list_key_hashes_classified db "names" "name" in
       check "corrupt index block list_key_hashes = corrupt single"
         (kind_of r = Some Duck_db.Corrupt_file
         && single_prefix (msg_of r)
         && same_msg r (Duck_db.list_key_hashes db "names" "name")));

  (* ---- io: base file deleted after lazy load ---- *)
  let p = at "io.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  Unix.unlink p;
  let r =
    Duck_db.update_by_key_classified db "defs" "id" (Duck_db.Int 42L)
      (fun r -> r)
  in
  check "deleted base update_by_key = io"
    (kind_of r = Some Duck_db.Io_error
    && same_msg r
         (Duck_db.update_by_key db "defs" "id" (Duck_db.Int 42L)
            (fun r -> r)));
  let r = Duck_db.list_key_hashes_classified db "defs" "id" in
  check "deleted base list_key_hashes = io"
    (kind_of r = Some Duck_db.Io_error
    && same_msg r (Duck_db.list_key_hashes db "defs" "id"));
  let r =
    Duck_db.sync_rows_classified db "defs" "id"
      [ [ Duck_db.Int 42L; Duck_db.Text "body00042" ] ]
  in
  check "deleted base sync_rows = io"
    (kind_of r = Some Duck_db.Io_error
    && same_msg r
         (Duck_db.sync_rows db "defs" "id"
            [ [ Duck_db.Int 42L; Duck_db.Text "body00042" ] ]));

  (* ---- other: base file replaced under us ---- *)
  let p = at "replaced.duck" in
  write_file p clean_data;
  let db = die (Duck_db.load p) in
  let other = at "other.duck" in
  seed other;
  (* phase 288: an identical-copy rename now rebinds
     (phase 287/288), so the replaced-base refusal
     pin uses different content: same size, middle
     byte flipped *)
  let other_data = read_file other in
  write_file other
    (flip other_data (String.length other_data / 2));
  Unix.rename other p;
  let r =
    Duck_db.update_by_key_classified db "defs" "id" (Duck_db.Int 42L)
      (fun r -> r)
  in
  check "replaced base update_by_key = other"
    (kind_of r = Some Duck_db.Other_error
    && same_msg r
         (Duck_db.update_by_key db "defs" "id" (Duck_db.Int 42L)
            (fun r -> r)));

  (* ---- journal B/E replay: single prefix, kind kept ---- *)
  let p = at "replay_b.duck" in
  seed p;
  let db = die (Duck_db.load p) in
  ignore
    (die
       (Duck_db.update_by_key db "defs" "id" (Duck_db.Int 42L)
          (fun _ -> [ Duck_db.Int 42L; Duck_db.Text "changed42" ])));
  die (Duck_db.save db p);
  let data = read_file p in
  (match find_sub data "body00042" with
   | None -> check "replay B fixture locates row" false
   | Some pos ->
       let p2 = at "replay_b_corrupt.duck" in
       write_file p2 (flip data (pos + 9));
       let r = Duck_db.load_classified p2 in
       check "replay B corrupt: kind + single prefix"
         (kind_of r = Some Duck_db.Corrupt_file
         && single_prefix (msg_of r)
         && same_msg r (Duck_db.load p2)));
  let p = at "replay_e.duck" in
  seed p;
  let db = die (Duck_db.load p) in
  ignore
    (die (Duck_db.delete_by_key db "defs" "id" (Duck_db.Int 42L)));
  die (Duck_db.save db p);
  let data = read_file p in
  (match find_sub data "body00042" with
   | None -> check "replay E fixture locates row" false
   | Some pos ->
       let p2 = at "replay_e_corrupt.duck" in
       write_file p2 (flip data (pos + 9));
       let r = Duck_db.load_classified p2 in
       check "replay E corrupt: kind + single prefix"
         (kind_of r = Some Duck_db.Corrupt_file
         && single_prefix (msg_of r)
         && same_msg r (Duck_db.load p2)));

  (* ---- classified write entries under the per-db lock ---- *)
  let db = die (Duck_db.load clean) in
  let errors = ref 0 in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 50 do
              let id = (t * 50) + i in
              match
                Duck_db.update_by_key_classified db "defs" "id"
                  (Duck_db.Int (Int64.of_int id))
                  (fun _ ->
                    [ Duck_db.Int (Int64.of_int id);
                      Duck_db.Text (Printf.sprintf "w%05d" id) ])
              with
              | Ok 1 -> ()
              | _ -> incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified update hammer clean" (!errors = 0);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
