(* Phase 108: blob family caller rewiring to the classified
   twins (phases 88/92/105).

   The twins existed but lib/blob_family_store.ml still called
   the plain swallowing forms.  The heaviest shapes are in the
   live blob_v2 path: [blob_v2_remove] read a corrupt
   blob_ref_v2 index as "not referenced" and deleted an
   in-use catalog row, after which Blob_store.remove unlinked
   its file; [blob_v2_hash_exists_result] read a corrupt
   blob_v2 hash index as [Ok false], so Blob_store reclaim
   unlinked a file whose row still exists (the exact outcome
   its comment says the result form exists to prevent).
   [blob_v2_update] reported [Ok false] on corruption, and
   the blob/blob_v2 delete cascades ignored ref-delete
   failures and persisted dangling refs.  This phase rewires
   every duck call in lib/blob_family_store.ml to the
   classified twin: read shapes (option/list/bool) are kept
   but log the failure to stderr, writes keep their result
   shape with the verbatim message, and composite deletes
   preflight every table they touch so a refusal writes
   nothing.  Sqlite path unchanged.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase108.exe
     _build/default/test/test_duck_phase108.exe *)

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

let die = function Ok v -> v | Error e -> failwith e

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

let find_sub_from data needle start =
  let n = String.length data and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub data i m = needle then Some i
    else go (i + 1)
  in
  go start

let find_sub data needle = find_sub_from data needle 0

(* last occurrence: index segments are written after the row
   segments, so the last copy of a key sits in its index *)
let find_last_sub data needle =
  let rec go start acc =
    match find_sub_from data needle start with
    | None -> acc
    | Some pos -> go (pos + 1) (Some pos)
  in
  go 0 None

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let hash64 i = Printf.sprintf "%064d" i

let blob_row i =
  { Duck_domain.blo_hash = Printf.sprintf "blohash%05d" i;
    blo_mime = "text/plain"; blo_bytes = 10L; blo_width = None;
    blo_height = None;
    blo_data = Printf.sprintf "bloval%05d" i;
    blo_created = Int64.of_int i }

let blob_v2_row i =
  { Duck_domain.bv2_id = Printf.sprintf "bv2%05d" i;
    bv2_session_id = Some "ses00001"; bv2_hash = hash64 i;
    bv2_mime = "text/plain"; bv2_bytes = 10L;
    bv2_name = Some (Printf.sprintf "bv2val%05d" i);
    bv2_width = None; bv2_height = None; bv2_duration_ms = None;
    bv2_metadata = None; bv2_created = Int64.of_int i;
    bv2_updated = Int64.of_int i }

(* seed a duck file beside [store_path]: 200 rows per blob
   table, every blob_v2 row referenced by ses00001 *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_upsert db ~id:"prj00001" ~worktree:"/wt0"
       ~vcs:None ~name:None ~now_ms:1L);
  die (Duck_domain.session_v2_init db);
  let cells =
    List.init 37 (fun j ->
        match j with
        | 0 -> Duck_db.Text "ses00001"
        | 1 -> Duck_db.Text "prj00001"
        | _ -> Duck_db.Null)
  in
  die (Duck_domain.session_v2_upsert db cells);
  die (Duck_domain.session_asset_init db);
  die (Duck_domain.blob_init db);
  die (Duck_domain.blob_ref_init db);
  die (Duck_domain.blob_v2_init db);
  die (Duck_domain.blob_ref_v2_init db);
  for i = 1 to 200 do
    die (Duck_domain.blob_put db (blob_row i));
    die
      (Duck_domain.blob_ref_put db
         { Duck_domain.bref_session_id = "ses00001";
           bref_message_id = Printf.sprintf "brefmsg%05d" i;
           bref_hash = Printf.sprintf "blohash%05d" i;
           bref_seq = Int64.of_int i });
    die (Duck_domain.blob_v2_put db (blob_v2_row i));
    die
      (Duck_domain.blob_ref_v2_put db
         { Duck_domain.br2_session_id = "ses00001";
           br2_message_id = Printf.sprintf "br2msg%05d" i;
           br2_blob_id = Printf.sprintf "bv2%05d" i;
           br2_seq = Int64.of_int i })
  done;
  List.iter
    (fun (t, c) -> die (Duck_db.create_index db t c))
    [ ("blob", "hash"); ("blob_ref", "session_id");
      ("blob_v2", "id"); ("blob_v2", "hash");
      ("blob_ref_v2", "session_id"); ("blob_ref_v2", "blob_id") ];
  die (Duck_db.save db duck_path);
  duck_path

let corrupt_with store_path find marker =
  let duck_path = seed_duck store_path in
  let data = read_file duck_path in
  let corrupt =
    match find data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt;
  (duck_path, corrupt)

let is_error = function Error _ -> true | Ok _ -> false

let error_message = function
  | Error e -> Sqlite_store.error_to_string e
  | Ok _ -> ""

let () =
  let dir = temp_dir "duck_phase108" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: family semantics unchanged ---- *)
  let clean_path = at "clean.db" in
  ignore (seed_duck clean_path);
  let store = open_store clean_path in
  check "clean blob get/list"
    (match Blob_family_store.blob_get store "blohash00042" with
     | Some r ->
         r.Duck_domain.blo_data = "bloval00042"
         && List.length (Blob_family_store.blob_list store) = 200
     | None -> false);
  check "clean blob_ref list_session"
    (List.length
       (Blob_family_store.blob_ref_list_session store "ses00001")
     = 200);
  check "clean blob_v2 get/list/hash_exists"
    (match Blob_family_store.blob_v2_get store "bv200042" with
     | Some r ->
         r.Duck_domain.bv2_hash = hash64 42
         && List.length (Blob_family_store.blob_v2_list store) = 200
         && Blob_family_store.blob_v2_hash_exists_result store
              (hash64 42)
            = Ok true
         && Blob_family_store.blob_v2_hash_exists_result store
              (hash64 9999)
            = Ok false
     | None -> false);
  check "clean blob_ref_v2 list/exists"
    (List.length
       (Blob_family_store.blob_ref_v2_list_session store "ses00001")
     = 200
    && Blob_family_store.blob_ref_v2_exists_blob store "bv200042"
    && not
         (Blob_family_store.blob_ref_v2_exists_blob store "bv299999"));
  check "clean blob put + ref put"
    (Blob_family_store.blob_put store (blob_row 201) = Ok ()
    && Blob_family_store.blob_ref_put store
         { Duck_domain.bref_session_id = "ses00001";
           bref_message_id = "brefmsg00201";
           bref_hash = "blohash00201"; bref_seq = 201L }
       = Ok ());
  check "clean fk refusals verbatim"
    (error_message
       (Blob_family_store.blob_ref_put store
          { Duck_domain.bref_session_id = "ses99999";
            bref_message_id = "m"; bref_hash = "blohash00001";
            bref_seq = 1L })
     = "FOREIGN KEY constraint failed: \
        blob_ref.session_id -> session_v2"
    && error_message
         (Blob_family_store.blob_ref_put store
            { Duck_domain.bref_session_id = "ses00001";
              bref_message_id = "m"; bref_hash = "blohash99999";
              bref_seq = 1L })
       = "FOREIGN KEY constraint failed: blob_ref.hash -> blob"
    && error_message
         (Blob_family_store.blob_ref_v2_put store
            { Duck_domain.br2_session_id = "ses00001";
              br2_message_id = "m"; br2_blob_id = "bv299999";
              br2_seq = 1L })
       = "FOREIGN KEY constraint failed: \
          blob_ref_v2.blob_id -> blob_v2");
  check "clean blob_v2 insert/update"
    (Blob_family_store.blob_v2_insert store (blob_v2_row 201) = Ok ()
    && Blob_family_store.blob_v2_update store "bv200201"
         ~name:(Some "renamed") ~metadata:None ~updated:999L
       = Ok true
    && Blob_family_store.blob_v2_update store "bv299999"
         ~name:(Some "x") ~metadata:None ~updated:999L
       = Ok false);
  check "clean blob_v2_remove in-use refused"
    (Blob_family_store.blob_v2_remove store "bv200001"
     = Ok Blob_family_store.Remove_in_use);
  check "clean blob_v2_remove unreferenced, hash gone"
    (match Blob_family_store.blob_v2_remove store "bv200201" with
     | Ok (Blob_family_store.Removed (row, false)) ->
         row.Duck_domain.bv2_id = "bv200201"
     | _ -> false);
  check "clean blob_v2_remove missing"
    (Blob_family_store.blob_v2_remove store "bv299999"
     = Ok Blob_family_store.Remove_not_found);
  ignore
    (Blob_family_store.blob_v2_put store
       { (blob_v2_row 202) with bv2_hash = hash64 1 });
  check "clean blob_v2_remove hash still used"
    (match Blob_family_store.blob_v2_remove store "bv200202" with
     | Ok (Blob_family_store.Removed (_, true)) -> true
     | _ -> false);
  check "clean blob_delete cascades refs"
    (Blob_family_store.blob_delete store "blohash00201" = Ok true
    && List.length
         (Blob_family_store.blob_ref_list_session store "ses00001")
       = 200);
  ignore (Blob_family_store.blob_v2_put store (blob_v2_row 203));
  ignore
    (Blob_family_store.blob_ref_v2_put store
       { Duck_domain.br2_session_id = "ses00001";
         br2_message_id = "br2msg00203"; br2_blob_id = "bv200203";
         br2_seq = 203L });
  check "clean blob_v2_delete cascades refs"
    (Blob_family_store.blob_v2_delete store "bv200203" = Ok true
    && not
         (Blob_family_store.blob_ref_v2_exists_blob store "bv200203"));

  (* ---- corrupt blob_ref_v2 index: remove must refuse ----
     DUCKDB7 checksums are per 256B sub-block; flipping the
     last copy of the blob id corrupts its index sub-block:
     the plain exists check read that as "not referenced". *)
  let path = at "corrupt_ref_index.db" in
  let duck_path, corrupt =
    corrupt_with path find_last_sub "bv200042"
  in
  let store = open_store path in
  check "corrupt ref index: exists shape kept (false)"
    (not (Blob_family_store.blob_ref_v2_exists_blob store "bv200042"));
  check "corrupt ref index: blob_v2_remove refuses, zero write"
    (is_error (Blob_family_store.blob_v2_remove store "bv200042")
    && read_file duck_path = corrupt);

  (* same shape through Blob_store.remove: the file must stay *)
  let path = at "corrupt_ref_index_store.db" in
  let _duck_path, _corrupt =
    corrupt_with path find_last_sub "bv200042"
  in
  let store = open_store path in
  let blob_dir = at "blobs1" in
  Unix.mkdir blob_dir 0o700;
  let blob_file = Filename.concat blob_dir (hash64 42) in
  write_file blob_file "synthetic-bytes";
  check "corrupt ref index: Blob_store.remove refuses, file kept"
    (is_error (Blob_store.remove store blob_dir "bv200042")
    && Sys.file_exists blob_file);

  (* ---- corrupt blob_v2 hash index: reclaim must not unlink ---- *)
  let path = at "corrupt_hash_index.db" in
  let _duck_path, _corrupt =
    corrupt_with path find_last_sub (hash64 42)
  in
  let store = open_store path in
  check "corrupt hash index: hash_exists_result is Error"
    (is_error
       (Blob_family_store.blob_v2_hash_exists_result store (hash64 42)));
  let blob_dir = at "blobs2" in
  Unix.mkdir blob_dir 0o700;
  let blob_file = Filename.concat blob_dir (hash64 42) in
  write_file blob_file "synthetic-bytes";
  Blob_store.release store blob_dir [ hash64 42 ];
  Blob_store.flush_released store blob_dir;
  check "corrupt hash index: reclaim keeps file"
    (Sys.file_exists blob_file);

  (* ---- corrupt blob_v2 row: update must refuse ---- *)
  let path = at "corrupt_bv2_row.db" in
  let duck_path, corrupt = corrupt_with path find_sub "bv2val00042" in
  let store = open_store path in
  check "corrupt blob_v2 row: get/list shapes kept"
    (Blob_family_store.blob_v2_get store "bv200042" = None
    && Blob_family_store.blob_v2_list store = []);
  check "corrupt blob_v2 row: update refuses, zero write"
    (is_error
       (Blob_family_store.blob_v2_update store "bv200042"
          ~name:(Some "x") ~metadata:None ~updated:999L)
    && read_file duck_path = corrupt);
  check "corrupt blob_v2 row: hash_exists meta still Ok true"
    (Blob_family_store.blob_v2_hash_exists_result store (hash64 42)
     = Ok true);

  (* ---- corrupt blob_ref row: blob_delete must refuse ---- *)
  let path = at "corrupt_bref_row.db" in
  let duck_path, corrupt =
    corrupt_with path find_sub "brefmsg00042"
  in
  let store = open_store path in
  check "corrupt blob_ref row: list shape kept"
    (Blob_family_store.blob_ref_list_session store "ses00001" = []);
  check "corrupt blob_ref row: blob_delete refuses, zero write"
    (is_error (Blob_family_store.blob_delete store "blohash00042")
    && read_file duck_path = corrupt);

  (* ---- corrupt blob_ref_v2 row: blob_v2_delete must refuse ---- *)
  let path = at "corrupt_br2_row.db" in
  let duck_path, corrupt = corrupt_with path find_sub "br2msg00042" in
  let store = open_store path in
  check "corrupt blob_ref_v2 row: list shape kept"
    (Blob_family_store.blob_ref_v2_list_session store "ses00001"
     = []);
  check "corrupt blob_ref_v2 row: blob_v2_delete refuses, zero write"
    (is_error (Blob_family_store.blob_v2_delete store "bv200042")
    && read_file duck_path = corrupt);

  (* ---- corrupt blob row: fk check reports corruption ---- *)
  let path = at "corrupt_blob_row.db" in
  let duck_path, corrupt = corrupt_with path find_sub "bloval00042" in
  let store = open_store path in
  check "corrupt blob row: get/list shapes kept"
    (Blob_family_store.blob_get store "blohash00042" = None
    && Blob_family_store.blob_list store = []);
  check "corrupt blob row: blob_put refuses, zero write"
    (is_error (Blob_family_store.blob_put store (blob_row 42))
    && read_file duck_path = corrupt);
  check "corrupt blob row: ref_put reports corrupt, not FK"
    (let msg =
       error_message
         (Blob_family_store.blob_ref_put store
            { Duck_domain.bref_session_id = "ses00001";
              bref_message_id = "brefmsg00999";
              bref_hash = "blohash00042"; bref_seq = 999L })
     in
     msg <> ""
     && msg
        <> "FOREIGN KEY constraint failed: blob_ref.hash -> blob"
     && read_file duck_path = corrupt);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  check "sqlite blob put/get"
    (Blob_family_store.blob_put store (blob_row 1) = Ok ()
    && match Blob_family_store.blob_get store "blohash00001" with
       | Some r -> r.Duck_domain.blo_data = "bloval00001"
       | None -> false);
  check "sqlite blob_v2 put/get/hash_exists/remove"
    (Blob_family_store.blob_v2_put store (blob_v2_row 1) = Ok ()
    && Blob_family_store.blob_v2_hash_exists_result store (hash64 1)
       = Ok true
    && match Blob_family_store.blob_v2_remove store "bv200001" with
       | Ok (Blob_family_store.Removed (_, false)) -> true
       | _ -> false);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
