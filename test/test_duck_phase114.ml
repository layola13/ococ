(* Phase 114: remove_session outer cascade rewiring to
   the classified twins.

   Phases 109-112 rewired the blob-release, codemode,
   instruction and inbox helpers inside the remove paths,
   and phase 113 rewired [Project_store.remove] with a
   full-table preflight.  The outer [Sqlite_store.
   remove_session] cascade itself still ran on the plain
   swallowing forms: descendant discovery through
   [session_v2_all] (a corrupt session segment reads as
   "no descendants", the root is deleted and the children
   are orphaned with a dangling parent_id), and every
   remaining child delete [ignore]d (session_asset /
   session_v2 / session_message / session_part / job /
   blob_ref plain delete_session, plus the classified
   instruction/inbox/codemode helpers whose refusal the
   outer cascade simply continued past).  A corrupt child
   segment therefore still deleted the session row (and
   its descendants) and persisted, leaving the corrupt
   table's rows orphaned, reported [Ok ()] silently; a
   corrupt session_v2 segment mutated the in-memory state
   and left the partial deletion to leak into the next
   persist.  This phase preflights every table the
   cascade touches through the classified full scans
   before mutating anything (descendants and blob hashes
   are computed from the same classified reads, inside
   the same locked section), rewires the remaining plain
   deletes and the [exists] session_v2 probe to the
   classified twins, and expands the [Project_store.
   remove] preflight to the transitive cascade tables so
   a refused session removal cannot orphan sessions under
   a deleted project.  Shapes are kept ([Ok ()] /
   [Not_found], as phases 109-112 pinned); a refusal
   writes nothing, releases no blob file, and logs to
   stderr.  Sqlite path unchanged.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase114.exe
     _build/default/test/test_duck_phase114.exe *)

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

let find_sub data needle =
  let n = String.length data and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub data i m = needle then Some i
    else go (i + 1)
  in
  go 0

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let hash64 i = Printf.sprintf "%064x" i

(* 200 sessions under prj00001 (ses00002 child of ses00001,
   ses00003 child of ses00002), one row per session in every
   table the remove cascade touches *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_domain.project_init db);
  die
    (Duck_domain.project_upsert db ~id:"prj00001" ~worktree:"/wt0"
       ~vcs:None ~name:None ~now_ms:1L);
  die (Duck_domain.session_v2_init db);
  for i = 1 to 200 do
    let sid = Printf.sprintf "ses%05d" i in
    let parent =
      match i with
      | 2 -> Duck_db.Text "ses00001"
      | 3 -> Duck_db.Text "ses00002"
      | _ -> Duck_db.Null
    in
    let cells =
      List.init 37 (fun j ->
          match j with
          | 0 -> Duck_db.Text sid
          | 1 -> Duck_db.Text "prj00001"
          | 3 -> parent
          | 6 -> Duck_db.Text (Printf.sprintf "sesslug%05d" i)
          | _ -> Duck_db.Null)
    in
    die (Duck_domain.session_v2_upsert db cells)
  done;
  die (Duck_domain.blob_init db);
  die (Duck_domain.blob_ref_init db);
  die (Duck_domain.blob_v2_init db);
  die (Duck_domain.blob_ref_v2_init db);
  die (Duck_domain.session_message_init db);
  die (Duck_domain.session_part_init db);
  die (Duck_domain.session_asset_init db);
  die (Duck_domain.job_init db);
  die (Duck_domain.session_inbox_init db);
  die (Duck_domain.instruction_entry_init db);
  die (Duck_domain.instruction_state_init db);
  die (Duck_domain.codemode_repl_blob_init db);
  die (Duck_domain.codemode_repl_blob_ref_init db);
  die (Duck_domain.codemode_repl_session_init db);
  for i = 1 to 200 do
    let sid = Printf.sprintf "ses%05d" i in
    let mid = Printf.sprintf "msg%05d" i in
    die
      (Duck_domain.blob_put db
         { Duck_domain.blo_hash = Printf.sprintf "oldhash%05d" i;
           blo_mime = "text/plain"; blo_bytes = 10L;
           blo_width = None; blo_height = None;
           blo_data = Printf.sprintf "oldval%05d" i;
           blo_created = 1L });
    die
      (Duck_domain.blob_v2_put db
         { Duck_domain.bv2_id = Printf.sprintf "blb%05d" i;
           bv2_session_id = Some sid; bv2_hash = hash64 i;
           bv2_mime = "text/plain"; bv2_bytes = 10L;
           bv2_name = Some (Printf.sprintf "blbname%05d" i);
           bv2_width = None; bv2_height = None;
           bv2_duration_ms = None; bv2_metadata = None;
           bv2_created = 1L; bv2_updated = 1L });
    die
      (Duck_domain.session_message_insert db
         { Duck_db.sm_id = mid; sm_session_id = sid;
           sm_type = "user"; sm_seq = i; sm_created = 1L;
           sm_updated = 1L;
           sm_data = Printf.sprintf "\"msgval%05d\"" i });
    die
      (Duck_domain.session_part_insert db
         { Duck_domain.sp_message_id = mid; sp_session_id = sid;
           sp_ordinal = 0; sp_type = "text"; sp_call_id = None;
           sp_created = 1L; sp_updated = 1L;
           sp_data = Printf.sprintf "\"partval%05d\"" i });
    die
      (Duck_domain.session_asset_put db
         { Duck_domain.sa_id = Printf.sprintf "ast%05d" i;
           sa_session_id = sid; sa_message_id = mid;
           sa_seq = Int64.of_int i; sa_position = 0L;
           sa_call_id = None; sa_source = "synthetic";
           sa_type = "file"; sa_mime = "text/plain";
           sa_name = None;
           sa_key = Printf.sprintf "astkey%05d" i;
           sa_blob_id = Some (Printf.sprintf "blb%05d" i);
           sa_path = None; sa_environment_id = None;
           sa_bytes = None; sa_width = None; sa_height = None;
           sa_duration_ms = None; sa_text = None;
           sa_created = 1L; sa_updated = 1L });
    die
      (Duck_domain.job_insert db
         { Duck_domain.jb_notification_id = Printf.sprintf "not%05d" i;
           jb_id = Printf.sprintf "job%05d" i;
           jb_session_id = sid; jb_child_session_id = None;
           jb_kind = "synthetic";
           jb_title = Some (Printf.sprintf "jobval%05d" i);
           jb_status = "done"; jb_output = None; jb_error = None;
           jb_recovery = "none"; jb_created = 1L;
           jb_updated = 1L });
    die
      (Duck_domain.session_inbox_insert_ignore db
         { Duck_domain.si_id = Printf.sprintf "inb%05d" i;
           si_session_id = sid; si_type = "synthetic";
           si_payload = Printf.sprintf "\"inpay%05d\"" i;
           si_delivery = "pending"; si_wake = false;
           si_enqueued_seq = i; si_created = Int64.of_int i });
    die
      (Duck_domain.instruction_entry_insert_ignore db
         { Duck_domain.ie_session_id = sid;
           ie_key = Printf.sprintf "key%05d" i;
           ie_value = Some (Printf.sprintf "\"ieval%05d\"" i);
           ie_removed = false; ie_created = Int64.of_int i;
           ie_updated = Int64.of_int i });
    die
      (Duck_domain.instruction_state_insert_ignore db
         { Duck_domain.is_session_id = sid; is_epoch_start = 0;
           is_through_seq = 0;
           is_initial = Printf.sprintf "{\"m\":\"iscur%05d\"}" i;
           is_current = Printf.sprintf "{\"m\":\"iscur%05d\"}" i });
    die
      (Duck_domain.blob_ref_put db
         { Duck_domain.bref_session_id = sid; bref_message_id = mid;
           bref_hash = Printf.sprintf "oldhash%05d" i;
           bref_seq = Int64.of_int i });
    die
      (Duck_domain.blob_ref_v2_put db
         { Duck_domain.br2_session_id = sid; br2_message_id = mid;
           br2_blob_id = Printf.sprintf "blb%05d" i;
           br2_seq = Int64.of_int i });
    die
      (Duck_domain.codemode_repl_blob_put db
         { Duck_domain.crb_hash = Printf.sprintf "crbhash%05d" i;
           crb_bytes = 10L;
           crb_data = Printf.sprintf "crbval%05d" i });
    die
      (Duck_domain.codemode_repl_blob_ref_put db
         { Duck_domain.crr_session_id = sid;
           crr_hash = Printf.sprintf "crbhash%05d" i });
    die
      (Duck_domain.codemode_repl_session_commit db
         { Duck_domain.crs_session_id = sid;
           crs_visible_seq = Int64.of_int i;
           crs_root_blob = Printf.sprintf "crsval%05d" i;
           crs_bytes = 10L;
           crs_metadata = Some (Printf.sprintf "crsmeta%05d" i);
           crs_updated = Int64.of_int i })
  done;
  die (Duck_db.create_index db "session_v2" "id");
  die (Duck_db.save db duck_path);
  duck_path

let corrupt_with store_path marker =
  let duck_path = seed_duck store_path in
  let data = read_file duck_path in
  let corrupt =
    match find_sub data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt;
  duck_path

let () =
  let dir = temp_dir "duck_phase114" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: shapes and cascade unchanged ---- *)
  let clean_dir = at "clean" in
  (try Unix.mkdir clean_dir 0o700 with Unix.Unix_error _ -> ());
  let path = Filename.concat clean_dir "clean.db" in
  ignore (seed_duck path);
  let blob_dir = Filename.concat clean_dir "blobs" in
  (try Unix.mkdir blob_dir 0o700 with Unix.Unix_error _ -> ());
  write_file (Filename.concat blob_dir (hash64 1)) "synthetic-1";
  write_file (Filename.concat blob_dir (hash64 42)) "synthetic-42";
  let store = open_store path in
  check "clean exists root/child/missing shapes"
    (Sqlite_store.exists store "session_v2" "ses00001" = Ok true
     && Sqlite_store.exists store "session_v2" "ses00003" = Ok true
     && Sqlite_store.exists store "session_v2" "sesmissing"
        = Ok false);
  check "clean remove root ok, missing not_found"
    (Sqlite_store.remove_session store "ses00001" = Ok ()
     && (match Sqlite_store.remove_session store "ses00001" with
         | Error (Sqlite_store.Not_found _) -> true
         | _ -> false)
     && Sqlite_store.exists store "session_v2" "ses00002" = Ok false
     && Sqlite_store.exists store "session_v2" "ses00003" = Ok false
     && Sqlite_store.exists store "session_v2" "ses00042" = Ok true
     && Project_store.get store "prj00001" <> None);
  check "clean cascade deletes tree rows, filler kept, blob kept"
    (let duck = die (Duck_db.load (path ^ ".duck")) in
     List.length (Duck_domain.session_v2_all duck) = 197
     && List.length (Duck_domain.session_message_all duck) = 197
     && List.length (Duck_domain.session_part_all duck) = 197
     && List.length (Duck_domain.session_asset_all duck) = 197
     && List.length (Duck_domain.job_all duck) = 197
     && List.length (Duck_domain.session_inbox_all duck) = 197
     && List.length (Duck_domain.instruction_entry_all duck) = 197
     && List.length (Duck_domain.instruction_state_all duck) = 197
     && List.length (Duck_domain.blob_ref_all duck) = 197
     && List.length (Duck_domain.blob_ref_v2_all duck) = 197
     && List.length (Duck_domain.blob_v2_all duck) = 197
     && List.length (Duck_domain.codemode_repl_session_all duck) = 197
     && List.length (Duck_domain.codemode_repl_blob_ref_all duck) = 197
     && List.length (Duck_domain.codemode_repl_blob_all duck) = 197
     && List.length (Duck_domain.blob_all duck) = 200);
  check "clean blob file released, filler file kept"
    (not (Sys.file_exists (Filename.concat blob_dir (hash64 1)))
     && Sys.file_exists (Filename.concat blob_dir (hash64 42)));

  (* ---- corrupt segment in any cascade table: remove
     refuses, writes nothing (no orphaned children, no
     partial cascade), shape kept ---- *)
  let corrupt_case label marker =
    let path = at (label ^ ".db") in
    let duck_path = corrupt_with path marker in
    let store = open_store path in
    let before = read_file duck_path in
    let shape = Sqlite_store.remove_session store "ses00001" in
    check
      ("corrupt " ^ label ^ ": remove refuses, zero writes")
      (shape = Ok () && read_file duck_path = before
       && Sqlite_store.exists store "session_v2" "ses00001"
          = Ok true)
  in
  corrupt_case "session_message" "msgval00042";
  corrupt_case "session_part" "partval00042";
  corrupt_case "session_asset" "astkey00042";
  corrupt_case "job" "jobval00042";
  corrupt_case "session_inbox" "inpay00042";
  corrupt_case "instruction_entry" "ieval00042";
  corrupt_case "blob_v2" "blbname00042";
  corrupt_case "codemode_repl_blob" "crbval00042";
  corrupt_case "session_v2" "sesslug00042";

  (* ---- corrupt child segment: project remove must not
     delete the project over a refused session cascade ---- *)
  let path = at "corrupt_project.db" in
  let duck_path = corrupt_with path "msgval00042" in
  let store = open_store path in
  let before = read_file duck_path in
  Project_store.remove store "prj00001";
  check "corrupt session_message: project remove zero writes"
    (read_file duck_path = before
     && Project_store.get store "prj00001" <> None
     && Sqlite_store.exists store "session_v2" "ses00001" = Ok true);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  let location =
    { Sqlite_store.project_id = "prj114"; directory = dir;
      slug = "p114"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  ignore (Sqlite_store.upsert_project store ~id:"prj114" ~worktree:dir ());
  ignore
    (Sqlite_store.create_session store ~id:"ses114" ~location ());
  check "sqlite remove_session ok then not_found"
    (Sqlite_store.remove_session store "ses114" = Ok ()
     && (match Sqlite_store.remove_session store "ses114" with
         | Error (Sqlite_store.Not_found _) -> true
         | _ -> false)
     && Sqlite_store.exists store "session_v2" "ses114" = Ok false);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
