(* Phase 133: remaining wiring-store caller rewiring to
   the classified twins.

   Phase 132 rewired the last plain-face caller with a
   real OCaml call site (mcp_resilience prune) and named
   the remaining plain faces: the event / job /
   account_state / project_directory / workspace /
   session_asset / session_part / account(+control)
   wiring stores, which have no OCaml callers yet, only
   tests, plus Sqlite_store.exists' workspace branch.
   Their reads still went through the plain swallowing
   forms: a corrupt segment read as a silent None / [] /
   false, indistinguishable from a missing row, with no
   stderr trace.  Their FK parent checks went through
   the plain fk_* helpers, so a corrupt parent segment
   was misreported as a missing parent (FOREIGN KEY
   constraint failed).  Account_store.account_delete
   ignored the account_state_clear_active result, so a
   corrupt account_state segment let the delete persist
   with the active pointer never cleared.  This phase
   rewires all eight stores (and the exists workspace
   branch) to the classified twins: read shapes kept,
   storage failures log to stderr, FK checks report
   corruption as corruption (a truly missing parent
   keeps the historical FK message verbatim), and
   account_delete preflights account_state so a refusal
   is zero-write.  Clean and sqlite semantics unchanged.
   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase133.exe
     _build/default/test/test_duck_phase133.exe *)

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

let contains data needle = find_sub data needle <> None

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let capture_stderr dir f =
  let path = Filename.concat dir "stderr.txt" in
  let fd =
    Unix.openfile path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
      0o600
  in
  let saved = Unix.dup Unix.stderr in
  Unix.dup2 fd Unix.stderr;
  Unix.close fd;
  let v =
    Fun.protect
      ~finally:(fun () ->
        flush stderr;
        Unix.dup2 saved Unix.stderr;
        Unix.close saved)
      f
  in
  (v, read_file path)

(* Seed a duck file beside [store_path] with 200 rows in
   each wiring-store table (marker values *val00042) plus
   the FK parents they reference, so every table gets its
   own lazy segment. *)
let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  List.iter
    (fun init -> die (init db))
    [ Duck_domain.account_init; Duck_domain.control_account_init;
      Duck_domain.account_state_init; Duck_domain.workspace_init;
      Duck_domain.project_init; Duck_domain.project_directory_init;
      Duck_domain.event_init; Duck_db.event_sequence_init;
      Duck_domain.job_init; Duck_domain.session_v2_init;
      Duck_domain.session_message_init; Duck_domain.session_part_init;
      Duck_domain.session_asset_init; Duck_domain.blob_v2_init ];
  (* FK parents first: raw-layer FK enforcement *)
  for i = 1 to 200 do
    die
      (Duck_domain.project_insert_ignore db
         { Duck_domain.pr_id = Printf.sprintf "pr%05d" i;
           pr_worktree = Printf.sprintf "/synthetic/pr%05d" i;
           pr_vcs = None;
           pr_name = Some (Printf.sprintf "prval%05d" i);
           pr_icon_url = None;
           pr_icon_url_override = None;
           pr_icon_color = None;
           pr_created = Int64.of_int i;
           pr_updated = Int64.of_int i;
           pr_initialized = None;
           pr_active = 1L;
           pr_archived = None;
           pr_sandboxes = "[]";
           pr_commands = None });
  done;
  die (Duck_db.event_sequence_put db "agg00133" 200 None);
  die
    (Duck_domain.session_v2_upsert db
       (Duck_db.Text "ses00133" :: Duck_db.Text "pr00042"
        :: List.init 35 (fun _ -> Duck_db.Null)));
  die
    (Duck_domain.blob_v2_insert db
       { Duck_domain.bv2_id = "bv00133";
         bv2_session_id = Some "ses00133";
         bv2_hash = "synthetic-hash-00133";
         bv2_mime = "text/plain";
         bv2_bytes = 1L;
         bv2_name = None;
         bv2_width = None;
         bv2_height = None;
         bv2_duration_ms = None;
         bv2_metadata = None;
         bv2_created = 1L;
         bv2_updated = 1L });
  for i = 1 to 200 do
    die
      (Duck_domain.session_message_insert db
         { Duck_db.sm_id = Printf.sprintf "msg%05d" i;
           sm_session_id = "ses00133";
           sm_type = "user";
           sm_seq = i;
           sm_created = Int64.of_int i;
           sm_updated = Int64.of_int i;
           sm_data = Printf.sprintf "msgval%05d" i })
  done;
  for i = 1 to 200 do
    die
      (Duck_domain.account_insert db
         { Duck_domain.ac_id = Printf.sprintf "acct%05d" i;
           ac_email =
             Printf.sprintf "acctval%05d@synthetic.invalid" i;
           ac_url = "https://synthetic.invalid";
           ac_access_token =
             Printf.sprintf "synthetic-access-%05d" i;
           ac_refresh_token =
             Printf.sprintf "synthetic-refresh-%05d" i;
           ac_token_expiry = None;
           ac_created = Int64.of_int i;
           ac_updated = Int64.of_int i });
    die
      (Duck_domain.control_account_insert db
         { Duck_domain.ca_email =
             Printf.sprintf "ctlval%05d@synthetic.invalid" i;
           ca_url = "https://synthetic.invalid";
           ca_access_token =
             Printf.sprintf "synthetic-access-%05d" i;
           ca_refresh_token =
             Printf.sprintf "synthetic-refresh-%05d" i;
           ca_token_expiry = None;
           ca_active = (if i = 42 then 1L else 0L);
           ca_created = Int64.of_int i;
           ca_updated = Int64.of_int i });
    die
      (Duck_domain.workspace_upsert db
         { Duck_domain.ws_id = Printf.sprintf "ws%05d" i;
           ws_provider = "synthetic";
           ws_binding = Some (Printf.sprintf "wsval%05d" i);
           ws_created_at = Int64.of_int i;
           ws_last_used_at = Int64.of_int i });
    die
      (Duck_domain.project_directory_upsert db
         { Duck_domain.pd_project_id = "pr00042";
           pd_directory = Printf.sprintf "/pdval%05d" i;
           pd_type = None;
           pd_strategy = None;
           pd_created = Int64.of_int i });
    die
      (Duck_domain.job_insert db
         { Duck_domain.jb_notification_id =
             Printf.sprintf "job%05d" i;
           jb_id = Printf.sprintf "jobid%05d" i;
           jb_session_id = "ses00133";
           jb_child_session_id = None;
           jb_kind = "synthetic";
           jb_title = Some (Printf.sprintf "jobval%05d" i);
           jb_status = "done";
           jb_output = None;
           jb_error = None;
           jb_recovery = "none";
           jb_created = Int64.of_int i;
           jb_updated = Int64.of_int i });
    die
      (Duck_domain.session_asset_put db
         { Duck_domain.sa_id = Printf.sprintf "asset%05d" i;
           sa_session_id = "ses00133";
           sa_message_id = "msg00042";
           sa_seq = Int64.of_int i;
           sa_position = 0L;
           sa_call_id = None;
           sa_source = "synthetic";
           sa_type = "file";
           sa_mime = "text/plain";
           sa_name = None;
           sa_key = Printf.sprintf "assetval%05d" i;
           sa_blob_id = Some "bv00133";
           sa_path = None;
           sa_environment_id = None;
           sa_bytes = None;
           sa_width = None;
           sa_height = None;
           sa_duration_ms = None;
           sa_text = None;
           sa_created = Int64.of_int i;
           sa_updated = Int64.of_int i });
    die
      (Duck_domain.session_part_insert db
         { Duck_domain.sp_message_id = "msg00042";
           sp_session_id = "ses00133";
           sp_ordinal = i;
           sp_type = "text";
           sp_call_id = None;
           sp_created = Int64.of_int i;
           sp_updated = Int64.of_int i;
           sp_data = Printf.sprintf "partval%05d" i });
    die
      (Duck_domain.event_insert db
         { Duck_domain.ev_id = Printf.sprintf "ev%05d" i;
           ev_aggregate_id = "agg00133";
           ev_seq = Int64.of_int i;
           ev_created = Int64.of_int i;
           ev_type = "synthetic";
           ev_data = Printf.sprintf "evval%05d" i })
  done;
  die
    (Duck_domain.account_state_set db (Some "acct00042")
       (Some "orgval00133"));
  die (Duck_db.save db duck_path);
  duck_path


let () =
  let dir = temp_dir "duck_phase133" in
  let at name = Filename.concat dir name in
  Duck_backend.note_explicit_duck true;

  (* ---- clean duck: every store reads/writes as before ---- *)
  let path = at "clean.db" in
  ignore (seed_duck path);
  let store = open_store path in
  let clean_reads () =
    Account_store.account_get store "acct00042" <> None
    && List.length (Account_store.account_list store) = 200
    && Account_store.control_get store
         "ctlval00042@synthetic.invalid"
         "https://synthetic.invalid"
       <> None
    && List.length (Account_store.control_list store) = 200
    && (match Account_state.get store with
        | Some s ->
            s.Account_state.active_account_id = Some "acct00042"
            && s.active_org_id = Some "orgval00133"
        | None -> false)
    && Workspace_store.get store "ws00042" <> None
    && List.length (Workspace_store.all store) = 200
    && Sqlite_store.exists store "workspace" "ws00042" = Ok true
    && Sqlite_store.exists store "workspace" "ws99999" = Ok false
    && Project_directory_store.get store "pr00042" "/pdval00042"
       <> None
    && List.length (Project_directory_store.list store "pr00042")
       = 200
    && Event_store.get store "ev00042" <> None
    && List.length (Event_store.list_by_aggregate store "agg00133")
       = 200
    && Job_store.get store "job00042" <> None
    && List.length (Job_store.list_by_session store "ses00133")
       = 200
    && Session_asset_store.get store "asset00042" <> None
    && List.length
         (Session_asset_store.list_by_session store "ses00133")
       = 200
    && Session_part_store.get store "msg00042" 42 <> None
    && List.length (Session_part_store.list_message store "msg00042")
       = 200
    && List.length (Session_part_store.list store) = 200
  in
  let ok, err = capture_stderr dir clean_reads in
  check "clean reads all eight stores, silent" (ok && err = "");
  let clean_writes () =
    let account_row =
      { Duck_domain.ac_id = "acct00999";
        ac_email = "acctval00999@synthetic.invalid";
        ac_url = "https://synthetic.invalid";
        ac_access_token = "synthetic-access-00999";
        ac_refresh_token = "synthetic-refresh-00999";
        ac_token_expiry = None;
        ac_created = 133L;
        ac_updated = 133L }
    in
    Account_store.account_insert store account_row = Ok ()
    && Account_store.account_delete store "acct00999" = Ok true
    && Account_store.account_delete store "acct00999" = Ok false
    && Job_store.update store "job99999" ~status:"done"
         ~output:None ~error:None
       = Ok false
    && Event_store.delete store "ev99999" = Ok false
    && Session_asset_store.delete store "asset99999" = Ok false
    && Session_part_store.delete store "msg00042" 99999 = Ok false
    && (Workspace_store.upsert store
          { Duck_domain.ws_id = "ws00999";
            ws_provider = "synthetic";
            ws_binding = Some "wsval00999";
            ws_created_at = 133L;
            ws_last_used_at = 133L };
        Workspace_store.get store "ws00999" <> None
        && (Workspace_store.remove store "ws00999";
            Workspace_store.get store "ws00999" = None))
    && (Project_directory_store.upsert store
          { Duck_domain.pd_project_id = "pr00042";
            pd_directory = "/pdval00999";
            pd_type = None;
            pd_strategy = None;
            pd_created = 133L };
        Project_directory_store.remove store "pr00042"
          "/pdval00999")
    && (Account_state.clear store;
        Account_state.get store = None
        && (Account_state.set store
              { Account_state.active_account_id =
                  Some "acct00042";
                active_org_id = Some "orgval00133" };
            Account_state.get store <> None))
  in
  let ok, err = capture_stderr dir clean_writes in
  check "clean writes all eight stores, silent" (ok && err = "");
  Sqlite_store.close store;

  (* ---- corrupt segment per family: shape kept, stderr,
     zero writes on refusal ---- *)
  let corrupt_case name marker f =
    let path = at (name ^ ".db") in
    let duck_path = seed_duck path in
    let data = read_file duck_path in
    let corrupt =
      match find_sub data marker with
      | Some pos -> flip data (pos + String.length marker - 1)
      | None -> failwith ("fixture marker not found: " ^ marker)
    in
    write_file duck_path corrupt;
    let store = open_store path in
    let ok, err = capture_stderr dir (fun () -> f store) in
    let zero_write = read_file duck_path = corrupt in
    Sqlite_store.close store;
    (ok, err, zero_write)
  in
  let ok, err, zero =
    corrupt_case "account" "acctval00042" (fun store ->
        Account_store.account_get store "acct00042" = None
        && Account_store.account_list store = [])
  in
  check "corrupt account: get/list shape kept, stderr, zero write"
    (ok && zero
     && contains err "account duck backend: get failed:"
     && contains err "account duck backend: list failed:");
  let ok, err, zero =
    corrupt_case "control" "ctlval00042" (fun store ->
        Account_store.control_get store
          "ctlval00042@synthetic.invalid"
          "https://synthetic.invalid"
        = None
        && Account_store.control_list store = [])
  in
  check "corrupt control_account: get/list shape, stderr, zero"
    (ok && zero
     && contains err "control_account duck backend: get failed:"
     && contains err "control_account duck backend: list failed:");
  let ok, err, zero =
    corrupt_case "account_state" "orgval00133" (fun store ->
        Account_state.get store = None)
  in
  check "corrupt account_state: get shape kept, stderr, zero"
    (ok && zero
     && contains err "account_state duck backend: get failed:");
  let ok, err, zero =
    corrupt_case "workspace" "wsval00042" (fun store ->
        Workspace_store.get store "ws00042" = None
        && Workspace_store.all store = []
        && Sqlite_store.exists store "workspace" "ws00042"
           = Ok false)
  in
  check "corrupt workspace: get/all/exists shape, stderr, zero"
    (ok && zero
     && contains err "workspace duck backend: get failed:"
     && contains err "workspace duck backend: all failed:"
     && contains err "workspace duck backend: exists failed:");
  let ok, err, zero =
    corrupt_case "pd" "pdval00042" (fun store ->
        Project_directory_store.get store "pr00042" "/pdval00042"
        = None
        && Project_directory_store.list store "pr00042" = [])
  in
  check "corrupt project_directory: get/list shape, stderr, zero"
    (ok && zero
     && contains err "project_directory duck backend: get failed:"
     && contains err "project_directory duck backend: list failed:");
  let ok, err, zero =
    corrupt_case "event" "evval00042" (fun store ->
        Event_store.get store "ev00042" = None
        && Event_store.list_by_aggregate store "agg00133" = [])
  in
  check "corrupt event: get/list shape kept, stderr, zero write"
    (ok && zero
     && contains err "event duck backend: get failed:"
     && contains err "event duck backend: list failed:");
  let ok, err, zero =
    corrupt_case "job" "jobval00042" (fun store ->
        Job_store.get store "job00042" = None
        && Job_store.list_by_session store "ses00133" = [])
  in
  check "corrupt job: get/list shape kept, stderr, zero write"
    (ok && zero
     && contains err "job duck backend: get failed:"
     && contains err "job duck backend: list failed:");
  let ok, err, zero =
    corrupt_case "asset" "assetval00042" (fun store ->
        Session_asset_store.get store "asset00042" = None
        && Session_asset_store.list_by_session store "ses00133"
           = [])
  in
  check "corrupt session_asset: get/list shape, stderr, zero"
    (ok && zero
     && contains err "session_asset duck backend: get failed:"
     && contains err "session_asset duck backend: list failed:");
  let ok, err, zero =
    corrupt_case "part" "partval00042" (fun store ->
        Session_part_store.get store "msg00042" 42 = None
        && Session_part_store.list_message store "msg00042" = []
        && Session_part_store.list store = [])
  in
  check "corrupt session_part: get/list shape, stderr, zero"
    (ok && zero
     && contains err "session_part duck backend: get failed:"
     && contains err "session_part duck backend: list failed:");

  (* corrupt account_state must refuse account_delete
     whole: no persisted delete with a stale active
     pointer *)
  let ok, _err, zero =
    corrupt_case "acctdel" "orgval00133" (fun store ->
        match Account_store.account_delete store "acct00042" with
        | Error _ -> true
        | Ok _ -> false)
  in
  check "corrupt account_state: account_delete refused, zero write"
    (ok && zero);

  (* corrupt FK parent is corruption, not a missing
     parent *)
  let ok, err, zero =
    corrupt_case "fkpd" "prval00042" (fun store ->
        Project_directory_store.upsert store
          { Duck_domain.pd_project_id = "pr00042";
            pd_directory = "/pdval00999";
            pd_type = None;
            pd_strategy = None;
            pd_created = 999L };
        true)
  in
  check "corrupt project parent: pd upsert dropped as corrupt"
    (ok && zero
     && contains err "project_directory duck backend: upsert dropped:"
     && not (contains err "FOREIGN KEY"));
  let ok, err, zero =
    corrupt_case "fkacct" "acctval00042" (fun store ->
        Account_state.set store
          { Account_state.active_account_id = Some "acct00042";
            active_org_id = Some "orgval00999" };
        true)
  in
  check "corrupt account parent: state set dropped as corrupt"
    (ok && zero
     && contains err "account_state duck backend: set dropped:"
     && not (contains err "FOREIGN KEY"));
  let ok, _err, zero =
    corrupt_case "fkpart" "msgval00042" (fun store ->
        match
          Session_part_store.put store
            { Duck_domain.sp_message_id = "msg00042";
              sp_session_id = "ses00133";
              sp_ordinal = 999;
              sp_type = "text";
              sp_call_id = None;
              sp_created = 999L;
              sp_updated = 999L;
              sp_data = "partval00999" }
        with
        | Error e ->
            not
              (contains (Sqlite_store.error_to_string e)
                 "FOREIGN KEY")
        | Ok () -> false)
  in
  check "corrupt message parent: part put refused as corrupt"
    (ok && zero);

  (* truly missing FK parent keeps the historical FK
     message verbatim *)
  let path = at "missing_fk.db" in
  ignore (seed_duck path);
  let store = open_store path in
  let (), err =
    capture_stderr dir (fun () ->
        Project_directory_store.upsert store
          { Duck_domain.pd_project_id = "pr99999";
            pd_directory = "/pdval00999";
            pd_type = None;
            pd_strategy = None;
            pd_created = 999L })
  in
  check "missing project parent: historical FK message verbatim"
    (contains err
       "project_directory duck backend: upsert dropped: \
        FOREIGN KEY constraint failed: \
        project_directory.project_id -> project");
  Sqlite_store.close store;

  (* ---- explicit sqlite: semantics unchanged ---- *)
  Duck_backend.note_explicit_duck true;
  let store = open_store (at "sqlite.db") in
  let sqlite_ok =
    Account_store.account_insert store
      { Duck_domain.ac_id = "acct00133";
        ac_email = "acctval00133@synthetic.invalid";
        ac_url = "https://synthetic.invalid";
        ac_access_token = "synthetic-access-00133";
        ac_refresh_token = "synthetic-refresh-00133";
        ac_token_expiry = None;
        ac_created = 133L;
        ac_updated = 133L }
    = Ok ()
    && Account_store.account_get store "acct00133" <> None
    && (Account_state.set store
          { Account_state.active_account_id = Some "acct00133";
            active_org_id = Some "orgval00133" };
        Account_state.get store <> None)
    && Account_store.account_delete store "acct00133" = Ok true
    && (Workspace_store.upsert store
          { Duck_domain.ws_id = "ws00133";
            ws_provider = "synthetic";
            ws_binding = Some "wsval00133";
            ws_created_at = 133L;
            ws_last_used_at = 133L };
        Workspace_store.get store "ws00133" <> None
        && List.length (Workspace_store.all store) = 1)
    && Job_store.insert store
         { Duck_domain.jb_notification_id = "job00133";
           jb_id = "jobid00133";
           jb_session_id = "ses00133";
           jb_child_session_id = None;
           jb_kind = "synthetic";
           jb_title = Some "jobval00133";
           jb_status = "done";
           jb_output = None;
           jb_error = None;
           jb_recovery = "none";
           jb_created = 133L;
           jb_updated = 133L }
       = Ok ()
    && Job_store.get store "job00133" <> None
    && Event_store.list_by_aggregate store "agg00133" = []
    && Project_directory_store.list store "pr00133" = []
    && Session_asset_store.list_by_session store "ses00133" = []
    && Session_part_store.list store = []
  in
  check "sqlite eight stores semantics unchanged" sqlite_ok;
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
