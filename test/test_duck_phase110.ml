(* Phase 110: codemode_repl caller rewiring to the
   classified twins.

   Phase 94 added classified twins for the codemode_repl
   writes and pinned the plain forms' swallowing: on a
   corrupt codemode_repl_blob_ref table the plain GC read
   "no references" and deleted every blob, the plain ref
   put inserted a duplicate, the plain copy copied nothing
   and reported [Ok].  The real callers still used the
   plain forms: [Codemode_repl_store] (codemode_exec /
   session_deep commit/load/delete/release/fork) and
   [Sqlite_store.remove_session], whose duck cleanup
   ignores the ref-delete error and then runs the plain
   GC -- a corrupt ref table there deletes all 200 live
   codemode blobs and persists.  The composite
   delete_persisted/fork sequence with [Result.bind], so a
   mid-sequence failure wrote no file, but the partial
   in-memory deletion leaked into the next successful
   persist.  This phase rewires every codemode_repl duck
   call in both modules to the classified twins, with a
   preflight of every table a composite touches so a
   refusal mutates nothing.  Shapes and messages are
   kept; failures log to stderr.  Sqlite path unchanged.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase110.exe
     _build/default/test/test_duck_phase110.exe *)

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

(* blob row, then blob_ref row, then blob hash-index meta *)
let find_second_sub data needle =
  match find_sub data needle with
  | None -> None
  | Some first -> find_sub_from data needle (first + 1)

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let session_row sid seq root =
  { Duck_domain.crs_session_id = sid; crs_visible_seq = seq;
    crs_root_blob = root; crs_bytes = 10L; crs_metadata = None;
    crs_updated = 999L }

(* 200 session_v2 + codemode session/blob rows; every blob
   referenced by [ref_owner] *)
let seed_duck store_path ~ref_owner =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_upsert db ~id:"prj00001" ~worktree:"/wt0"
       ~vcs:None ~name:None ~now_ms:1L);
  die (Duck_domain.session_v2_init db);
  for i = 1 to 200 do
    let sid = Printf.sprintf "ses%05d" i in
    let cells =
      List.init 37 (fun j ->
          match j with
          | 0 -> Duck_db.Text sid
          | 1 -> Duck_db.Text "prj00001"
          | _ -> Duck_db.Null)
    in
    die (Duck_domain.session_v2_upsert db cells)
  done;
  die (Duck_domain.codemode_repl_blob_init db);
  die (Duck_domain.codemode_repl_blob_ref_init db);
  die (Duck_domain.codemode_repl_session_init db);
  for i = 1 to 200 do
    die
      (Duck_domain.codemode_repl_blob_put db
         { Duck_domain.crb_hash = Printf.sprintf "crbhash%05d" i;
           crb_bytes = 10L;
           crb_data = Printf.sprintf "crbval%05d" i });
    die
      (Duck_domain.codemode_repl_blob_ref_put db
         { Duck_domain.crr_session_id = ref_owner;
           crr_hash = Printf.sprintf "crbhash%05d" i });
    die
      (Duck_domain.codemode_repl_session_commit db
         { Duck_domain.crs_session_id = Printf.sprintf "ses%05d" i;
           crs_visible_seq = Int64.of_int i;
           crs_root_blob = Printf.sprintf "crsval%05d" i;
           crs_bytes = 10L;
           crs_metadata = Some (Printf.sprintf "crsmeta%05d" i);
           crs_updated = Int64.of_int i })
  done;
  List.iter
    (fun (t, c) -> die (Duck_db.create_index db t c))
    [ ("codemode_repl_blob", "hash");
      ("codemode_repl_blob_ref", "session_id");
      ("codemode_repl_session", "session_id") ];
  die (Duck_db.save db duck_path);
  duck_path

let corrupt_with store_path ~ref_owner find marker =
  let duck_path = seed_duck store_path ~ref_owner in
  let data = read_file duck_path in
  let corrupt =
    match find data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt;
  duck_path

let () =
  let dir = temp_dir "duck_phase110" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: shapes and semantics unchanged ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path ~ref_owner:"ses00001");
  let store = open_store path in
  check "clean session get/list"
    ((match Codemode_repl_store.session_get store "ses00042" with
      | Some r -> r.Duck_domain.crs_visible_seq = 42L
      | None -> false)
    && List.length (Codemode_repl_store.session_list store) = 200);
  check "clean commit monotonic + fk message verbatim"
    (Codemode_repl_store.session_commit store
       (session_row "ses00042" 1L "crsnew")
     = Ok ()
    && (match Codemode_repl_store.session_get store "ses00042" with
        | Some r ->
            r.Duck_domain.crs_visible_seq = 42L
            && r.crs_root_blob = "crsnew"
        | None -> false)
    && Codemode_repl_store.session_commit store
         (session_row "missing" 1L "x")
       = Error
           (Sqlite_store.Invalid
              "FOREIGN KEY constraint failed: \
               codemode_repl_session.session_id -> session_v2"));
  check "clean blob get/list/put/delete"
    (List.length (Codemode_repl_store.blob_list store) = 200
    && Codemode_repl_store.blob_put store
         { Duck_domain.crb_hash = "newhash"; crb_bytes = 1L;
           crb_data = "v" }
       = Ok ()
    && Codemode_repl_store.blob_delete store "newhash" = Ok true
    && Codemode_repl_store.blob_get store "newhash" = None);
  check "clean ref put-ignore + list"
    (Codemode_repl_store.blob_ref_put store
       { Duck_domain.crr_session_id = "ses00001";
         crr_hash = "crbhash00042" }
     = Ok ()
    && List.length
         (Codemode_repl_store.blob_ref_list_session store "ses00001")
       = 200);
  Codemode_repl_store.fork store ~source_id:"ses00001"
    ~target_id:"ses00002" ~through_seq:10;
  check "clean fork copies snapshot + refs"
    ((match Codemode_repl_store.session_get store "ses00002" with
      | Some r -> r.Duck_domain.crs_root_blob = "crsval00001"
      | None -> false)
    && List.length
         (Codemode_repl_store.blob_ref_list_session store "ses00002")
       = 200);
  check "clean release_from keep/drop"
    (not
       (Codemode_repl_store.release_from store
          ~session_id:"ses00043" ~seq:999)
    && Codemode_repl_store.release_from store
         ~session_id:"ses00043" ~seq:43
    && Codemode_repl_store.session_get store "ses00043" = None);

  (* clean delete_persisted GC: shared blob kept, rest gone *)
  let path = at "clean_gc.db" in
  ignore (seed_duck path ~ref_owner:"ses00001");
  let store = open_store path in
  ignore
    (Codemode_repl_store.blob_ref_put store
       { Duck_domain.crr_session_id = "ses00002";
         crr_hash = "crbhash00001" });
  Codemode_repl_store.delete_persisted store ~session_id:"ses00001";
  check "clean delete_persisted gc keeps shared blob only"
    (Codemode_repl_store.session_get store "ses00001" = None
    && Codemode_repl_store.blob_ref_list_session store "ses00001"
       = []
    && List.length (Codemode_repl_store.blob_list store) = 1
    && Codemode_repl_store.blob_get store "crbhash00001" <> None);

  (* ---- corrupt ref, survivor owns refs: remove_session
     GC must not delete the live blobs ---- *)
  let path = at "corrupt_ref_remove.db" in
  ignore
    (corrupt_with path ~ref_owner:"ses00002" find_second_sub
       "crbhash00042");
  let store = open_store path in
  check "corrupt ref: remove_session shape kept"
    (Sqlite_store.remove_session store "ses00001" = Ok ());
  check "corrupt ref: remove_session gc keeps all live blobs"
    (List.length (Codemode_repl_store.blob_list store) = 200);

  (* ---- corrupt ref: delete_persisted refusal mutates
     nothing, not even in memory for the next persist ---- *)
  let path = at "corrupt_ref_delete.db" in
  let duck_path =
    corrupt_with path ~ref_owner:"ses00001" find_second_sub
      "crbhash00042"
  in
  let before = read_file duck_path in
  let store = open_store path in
  Codemode_repl_store.delete_persisted store ~session_id:"ses00001";
  check "corrupt ref: delete_persisted writes nothing"
    (read_file duck_path = before);
  ignore
    (Codemode_repl_store.blob_put store
       { Duck_domain.crb_hash = "newhash"; crb_bytes = 1L;
         crb_data = "v" });
  check "corrupt ref: no partial deletion leaks into persist"
    (Codemode_repl_store.session_get store "ses00001" <> None
    && List.length (Codemode_repl_store.blob_list store) = 201);

  (* ---- corrupt ref: fork refusal keeps the target ---- *)
  let path = at "corrupt_ref_fork.db" in
  let duck_path =
    corrupt_with path ~ref_owner:"ses00001" find_second_sub
      "crbhash00042"
  in
  let before = read_file duck_path in
  let store = open_store path in
  Codemode_repl_store.fork store ~source_id:"ses00001"
    ~target_id:"ses00002" ~through_seq:10;
  check "corrupt ref: fork writes nothing"
    (read_file duck_path = before);
  ignore
    (Codemode_repl_store.blob_put store
       { Duck_domain.crb_hash = "newhash"; crb_bytes = 1L;
         crb_data = "v" });
  check "corrupt ref: fork target survives next persist"
    (match Codemode_repl_store.session_get store "ses00002" with
     | Some r -> r.Duck_domain.crs_root_blob = "crsval00002"
     | None -> false);

  (* ---- corrupt ref: ref_put refuses, no duplicate;
     read shapes kept ---- *)
  let path = at "corrupt_ref_put.db" in
  let duck_path =
    corrupt_with path ~ref_owner:"ses00001" find_second_sub
      "crbhash00042"
  in
  let before = read_file duck_path in
  let store = open_store path in
  check "corrupt ref: ref_list shape kept, blob table readable"
    (Codemode_repl_store.blob_ref_list_session store "ses00001" = []
    && List.length (Codemode_repl_store.blob_list store) = 200);
  check "corrupt ref: ref_put refused, file unchanged"
    ((match
        Codemode_repl_store.blob_ref_put store
          { Duck_domain.crr_session_id = "ses00001";
            crr_hash = "crbhash00042" }
      with
      | Error _ -> true
      | Ok () -> false)
    && read_file duck_path = before);

  (* ---- corrupt blob row: read shapes kept, put refused ---- *)
  let path = at "corrupt_blob.db" in
  let duck_path =
    corrupt_with path ~ref_owner:"ses00001" find_sub "crbval00042"
  in
  let before = read_file duck_path in
  let store = open_store path in
  check "corrupt blob: get/list shapes kept"
    (Codemode_repl_store.blob_get store "crbhash00042" = None
    && Codemode_repl_store.blob_list store = []);
  check "corrupt blob: put refused, file unchanged"
    ((match
        Codemode_repl_store.blob_put store
          { Duck_domain.crb_hash = "newhash"; crb_bytes = 1L;
            crb_data = "v" }
      with
      | Error _ -> true
      | Ok () -> false)
    && read_file duck_path = before);

  (* ---- corrupt session row: read shapes kept, commit and
     release_from refuse without writing ---- *)
  let path = at "corrupt_session.db" in
  let duck_path =
    corrupt_with path ~ref_owner:"ses00001" find_sub "crsval00042"
  in
  let before = read_file duck_path in
  let store = open_store path in
  check "corrupt session: get/list shapes kept"
    (Codemode_repl_store.session_get store "ses00042" = None
    && Codemode_repl_store.session_list store = []);
  check "corrupt session: commit refused, file unchanged"
    ((match
        Codemode_repl_store.session_commit store
          (session_row "ses00042" 1L "crsnew")
      with
      | Error _ -> true
      | Ok () -> false)
    && read_file duck_path = before);
  check "corrupt session: release_from drops nothing"
    (not
       (Codemode_repl_store.release_from store
          ~session_id:"ses00042" ~seq:1)
    && read_file duck_path = before);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  let location =
    { Sqlite_store.project_id = "prj110"; directory = dir;
      slug = "p110"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  ignore (Sqlite_store.upsert_project store ~id:"prj110" ~worktree:dir ());
  ignore
    (Sqlite_store.create_session store ~id:"ses110" ~location ());
  check "sqlite codemode commit/get/blob/ref/delete_persisted"
    (Codemode_repl_store.session_commit store
       (session_row "ses110" 5L "root")
     = Ok ()
    && (match Codemode_repl_store.session_get store "ses110" with
        | Some r -> r.Duck_domain.crs_visible_seq = 5L
        | None -> false)
    && Codemode_repl_store.blob_put store
         { Duck_domain.crb_hash = "h110"; crb_bytes = 1L; crb_data = "v" }
       = Ok ()
    && Codemode_repl_store.blob_ref_put store
         { Duck_domain.crr_session_id = "ses110"; crr_hash = "h110" }
       = Ok ()
    && List.length
         (Codemode_repl_store.blob_ref_list_session store "ses110")
       = 1
    && (Codemode_repl_store.delete_persisted store
          ~session_id:"ses110";
        Codemode_repl_store.session_get store "ses110" = None
        && Codemode_repl_store.blob_get store "h110" = None));

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
