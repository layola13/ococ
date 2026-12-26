(* Phase 109: sqlite_store blob-release caller rewiring to
   the classified twins.

   Phase 108 rewired lib/blob_family_store.ml, but the
   session/message deletion path in lib/sqlite_store.ml still
   reached the same files through three plain swallowing
   helpers: [release_blob_files] read a corrupt blob_v2 hash
   index as "no row names this hash" and unlinked a live
   blob file still referenced by another session;
   [duck_release_refs] read a corrupt session_asset table as
   "no asset names this blob" and deleted the in-use
   blob_v2 catalog row (the file then went too);
   [duck_referenced_hashes] swallowed read failures
   silently.  This phase rewires all three helpers to the
   classified twins: shapes are kept (unit / hash list),
   failures log to stderr, an unreadable reference check
   never unlinks and never deletes a catalog row, and
   [duck_release_refs] preflights both tables it decides
   from so a refusal writes nothing.  Sqlite path unchanged.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase109.exe
     _build/default/test/test_duck_phase109.exe *)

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

let blob_v2_row i =
  { Duck_domain.bv2_id = Printf.sprintf "bv2%05d" i;
    bv2_session_id = Some "ses00001"; bv2_hash = hash64 i;
    bv2_mime = "text/plain"; bv2_bytes = 10L;
    bv2_name = Some (Printf.sprintf "bv2val%05d" i);
    bv2_width = None; bv2_height = None; bv2_duration_ms = None;
    bv2_metadata = None; bv2_created = Int64.of_int i;
    bv2_updated = Int64.of_int i }

let asset_row i =
  { Duck_domain.sa_id = Printf.sprintf "asset%05d" i;
    sa_session_id = "ses00002";
    sa_message_id = Printf.sprintf "assetmsg%05d" i;
    sa_seq = Int64.of_int i; sa_position = 0L; sa_call_id = None;
    sa_source = "synthetic"; sa_type = "file";
    sa_mime = "text/plain"; sa_name = None;
    sa_key = Printf.sprintf "assetkey%05d" i;
    sa_blob_id = Some (Printf.sprintf "bv2%05d" i);
    sa_path = None; sa_environment_id = None; sa_bytes = None;
    sa_width = None; sa_height = None; sa_duration_ms = None;
    sa_text = None;
    sa_created = Int64.of_int i; sa_updated = Int64.of_int i }

(* seed a duck file beside [store_path]: 200 blob_v2 rows
   referenced by ses00001; [shared] adds a ses00002 ref to
   bv200042, [assets] adds 200 ses00002 asset rows naming
   every blob.  The blob file for hash 42 is staged in the
   store's default blob dir. *)
let seed_duck store_path ~shared ~assets ?(message=false) () =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_upsert db ~id:"prj00001" ~worktree:"/wt0"
       ~vcs:None ~name:None ~now_ms:1L);
  die (Duck_domain.session_v2_init db);
  List.iter
    (fun sid ->
      let cells =
        List.init 37 (fun j ->
            match j with
            | 0 -> Duck_db.Text sid
            | 1 -> Duck_db.Text "prj00001"
            | _ -> Duck_db.Null)
      in
      die (Duck_domain.session_v2_upsert db cells))
    [ "ses00001"; "ses00002" ];
  die (Duck_domain.session_asset_init db);
  die (Duck_domain.blob_v2_init db);
  die (Duck_domain.blob_ref_v2_init db);
  for i = 1 to 200 do
    die (Duck_domain.blob_v2_put db (blob_v2_row i));
    die
      (Duck_domain.blob_ref_v2_put db
         { Duck_domain.br2_session_id = "ses00001";
           br2_message_id = Printf.sprintf "br2msg%05d" i;
           br2_blob_id = Printf.sprintf "bv2%05d" i;
           br2_seq = Int64.of_int i });
    if assets then die (Duck_domain.session_asset_put db (asset_row i))
  done;
  if shared then
    die
      (Duck_domain.blob_ref_v2_put db
         { Duck_domain.br2_session_id = "ses00002";
           br2_message_id = "br2shared42"; br2_blob_id = "bv200042";
           br2_seq = 42L });
  if message then begin
    die (Duck_domain.session_message_init db);
    die
      (Duck_domain.session_message_insert db
         { Duck_db.sm_id = "br2msg00042"; sm_session_id = "ses00001";
           sm_type = "user"; sm_seq = 42; sm_created = 42L;
           sm_updated = 42L; sm_data = "{}" })
  end;
  List.iter
    (fun (t, c) -> die (Duck_db.create_index db t c))
    [ ("blob_v2", "id"); ("blob_v2", "hash");
      ("blob_ref_v2", "session_id"); ("blob_ref_v2", "blob_id") ];
  die (Duck_db.save db duck_path);
  let blob_dir = Filename.concat (Filename.dirname store_path) "blobs" in
  (try Unix.mkdir blob_dir 0o700 with Unix.Unix_error _ -> ());
  let blob_file = Filename.concat blob_dir (hash64 42) in
  write_file blob_file "synthetic-bytes";
  (duck_path, blob_file)

let corrupt_with store_path ~shared ~assets ?(message=false) find marker =
  let duck_path, blob_file =
    seed_duck store_path ~shared ~assets ~message ()
  in
  let data = read_file duck_path in
  let corrupt =
    match find data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt;
  (duck_path, blob_file)

let bv2_present store =
  Blob_family_store.blob_v2_get store "bv200042" <> None

let () =
  let dir = temp_dir "duck_phase109" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck, sole reference: row + file released ---- *)
  let path = at "clean_sole.db" in
  let _duck, blob_file = seed_duck path ~shared:false ~assets:false () in
  let store = open_store path in
  check "clean sole: remove_session ok"
    (Sqlite_store.remove_session store "ses00001" = Ok ());
  check "clean sole: blob row + file released"
    (not (bv2_present store) && not (Sys.file_exists blob_file));
  check "clean sole: missing session shape kept"
    (match Sqlite_store.remove_session store "ses00001" with
     | Error (Sqlite_store.Not_found _) -> true
     | _ -> false);

  (* ---- clean duck, shared reference: row + file kept ---- *)
  let path = at "clean_shared.db" in
  let _duck, blob_file = seed_duck path ~shared:true ~assets:false () in
  let store = open_store path in
  check "clean shared: remove_session ok"
    (Sqlite_store.remove_session store "ses00001" = Ok ());
  check "clean shared: blob row + file kept"
    (bv2_present store && Sys.file_exists blob_file
    && List.length
         (Blob_family_store.blob_ref_v2_list_session store "ses00002")
       = 1);

  (* ---- corrupt blob_v2 hash index, shared reference:
     the release check must not unlink the live file ---- *)
  let path = at "corrupt_hash_index.db" in
  let _duck, blob_file =
    corrupt_with path ~shared:true ~assets:false ~message:true
      find_last_sub (hash64 42)
  in
  let store = open_store path in
  check "corrupt hash index: delete_message shape kept"
    (Sqlite_store.delete_message store "br2msg00042" = Ok true);
  check "corrupt hash index: live file kept"
    (Sys.file_exists blob_file);
  check "corrupt hash index: blob row kept"
    (bv2_present store);

  (* ---- corrupt session_asset rows naming the blob:
     release must refuse, catalog row + refs + file kept ---- *)
  let path = at "corrupt_asset.db" in
  let _duck, blob_file =
    corrupt_with path ~shared:false ~assets:true find_sub
      "assetkey00042"
  in
  let store = open_store path in
  check "corrupt asset: remove_session shape kept"
    (Sqlite_store.remove_session store "ses00001" = Ok ());
  check "corrupt asset: blob row + file kept"
    (bv2_present store && Sys.file_exists blob_file);
  (* the outer remove still deletes the session (and its
     refs cascade); the helper refusal is what keeps every
     catalog row *)
  check "corrupt asset: catalog rows kept (helper refusal)"
    (List.length (Blob_family_store.blob_v2_list store) = 200);

  (* ---- corrupt blob_ref_v2 rows: nothing released ---- *)
  let path = at "corrupt_ref.db" in
  let _duck, blob_file =
    corrupt_with path ~shared:false ~assets:false find_sub
      "br2msg00042"
  in
  let store = open_store path in
  check "corrupt ref: remove_session shape kept"
    (Sqlite_store.remove_session store "ses00001" = Ok ());
  check "corrupt ref: blob row + file kept"
    (bv2_present store && Sys.file_exists blob_file);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  let location =
    { Sqlite_store.project_id = "prj109"; directory = dir;
      slug = "p109"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  ignore (Sqlite_store.upsert_project store ~id:"prj109" ~worktree:dir ());
  ignore
    (Sqlite_store.create_session store ~id:"ses109" ~location ());
  check "sqlite remove_session ok then not_found"
    (Sqlite_store.remove_session store "ses109" = Ok ()
    && match Sqlite_store.remove_session store "ses109" with
       | Error (Sqlite_store.Not_found _) -> true
       | _ -> false);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
