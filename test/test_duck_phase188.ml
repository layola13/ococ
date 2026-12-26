(* Phase 188: ococ thin-client residual families over the
   daemon: worktree_create/remove, workspace_store,
   event/event_sequence remaining entries (latest_seq /
   owner / claim / release / append / log_read /
   scan_type + event_store), account / control_account /
   account_state, artifact / automation.
   OPENCODE_DUCK_DAEMON=<socket> routes them through the
   frame protocol; unset (or empty) keeps the embedded
   path.  A set-but-unreachable or wrong-db daemon is an
   explicit stderr error with the embedded shapes kept
   and NO silent fallback to the embedded file.
   Synthetic data only (synthetic tokens, no real keys). *)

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

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck188-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let wait_for pred =
  let rec go n =
    if pred () then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.01;
      go (n - 1)
    end
  in
  go 500

let start_server db sock max_clients =
  let result = ref None in
  let _thread =
    Thread.create
      (fun () ->
        result :=
          Some
            (try
               Duck_serve.serve ~db_path:db ~socket_path:sock
                 ~busy_timeout_ms:0 ~max_clients ()
             with exn ->
               Error
                 (Duck_db.classified Duck_db.Other_error
                    (Printexc.to_string exn))))
      ()
  in
  ignore (wait_for (fun () -> Sys.file_exists sock));
  result

let raw_call sock op args =
  let client = Duck_serve.connect sock in
  ignore (Duck_serve.call client "hello" [ "1" ]);
  let r = Duck_serve.call client op args in
  (try ignore (Duck_serve.call client "close" [])
   with Unix.Unix_error _ -> ());
  (try Duck_serve.close_client client with Unix.Unix_error _ -> ());
  r

let raw_rows sock table =
  match raw_call sock "row_list" [ table ] with
  | Ok (n :: ncols :: rest) -> (
      match (int_of_string_opt n, int_of_string_opt ncols) with
      | Some n, Some ncols when List.length rest = n * ncols ->
          let rec take k acc = function
            | [] -> (List.rev acc, [])
            | x :: xs ->
                if k = 0 then (List.rev acc, x :: xs)
                else take (k - 1) (x :: acc) xs
          in
          let rec rows acc fields =
            if fields = [] then List.rev acc
            else
              let row, rest = take ncols [] fields in
              rows (row :: acc) rest
          in
          rows [] rest
      | _ -> [])
  | _ -> []

let raw_has sock table col_idx value =
  List.exists
    (fun row -> List.nth_opt row col_idx = Some ("T" ^ value))
    (raw_rows sock table)

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in ic)
    (fun () -> really_input_string ic (in_channel_length ic))

let is_error = function Error _ -> true | Ok _ -> false

let account_row id created =
  { Duck_domain.ac_id = id; ac_email = id ^ "@synthetic.invalid";
    ac_url = "https://synthetic.invalid";
    ac_access_token = "synthetic-access-" ^ id;
    ac_refresh_token = "synthetic-refresh-" ^ id;
    ac_token_expiry = None; ac_created = created;
    ac_updated = created }

let control_row email created =
  { Duck_domain.ca_email = email;
    ca_url = "https://synthetic.invalid";
    ca_access_token = "synthetic-access";
    ca_refresh_token = "synthetic-refresh";
    ca_token_expiry = None; ca_active = 0L;
    ca_created = created; ca_updated = created }

let artifact_row id updated =
  { Duck_domain.art_id = id; art_project_id = "prj188";
    art_session_id = None; art_directory = "/tmp";
    art_provider = "synthetic"; art_title = id;
    art_entry = "index.html"; art_url = "https://synthetic.invalid";
    art_visibility = None; art_destination = None;
    art_manifest = None; art_receipt = None;
    art_created = 100L; art_updated = updated }

let automation_row id created =
  { Duck_domain.aut_id = id; aut_project_id = "prj188";
    aut_session_id = None; aut_directory = "/tmp";
    aut_name = id; aut_trigger = None; aut_tz = "UTC";
    aut_action = None; aut_status = "active";
    aut_next_due_at = None; aut_expires_at = None;
    aut_run_count = 0L; aut_failures = 0L; aut_last_run_at = None;
    aut_last_message_id = None; aut_last_outcome = None;
    aut_last_output = None; aut_timeout = None;
    aut_retry_at = None; aut_state = None;
    aut_event_position = None; aut_created = created;
    aut_updated = created }

let () =
  let dir = tmpdir "main" in
  let store_path = Filename.concat dir "opencode.db" in
  let duck_path = store_path ^ ".duck" in
  let sock = Filename.concat dir "duck.sock" in
  let db =
    match Sqlite_store.open_store store_path with
    | Ok db -> db
    | Error _ -> failwith "open_store"
  in
  (* phase192: embedded sections pin [off] explicitly;
     unset/empty is now the auto daemon default *)
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "default embedded project+worktree seed"
    (Sqlite_store.upsert_project db ~id:"prj188" ~worktree:dir ()
     = Ok ()
    && Sqlite_store.worktree_create db ~project_id:"prj188"
         ~directory:"/tmp/wt188a" ()
       = Ok true);
  Workspace_store.upsert db
    { Duck_domain.ws_id = "ws188"; ws_provider = "local";
      ws_binding = None; ws_created_at = 100L;
      ws_last_used_at = 100L };
  check "default embedded workspace get/all"
    ((match Workspace_store.get db "ws188" with
      | Some r -> r.Duck_domain.ws_provider = "local"
      | None -> false)
    && List.length (Workspace_store.all db) = 1);
  check "default embedded event claim+append+latest+owner"
    (Event_sequence.claim_owner db "agg188" "ownerA"
    && not (Event_sequence.claim_owner db "agg188" "ownerB")
    && (match
          Event_sequence.append db ~owner:"ownerA"
            ~aggregate_id:"agg188" ~type_:"synthetic.one"
            ~data:(Json.Object [ ("n", Json.Number "1") ]) ()
        with
        | Ok e -> e.Sqlite_store.seq = 0
        | Error _ -> false)
    && Event_sequence.latest_seq db "agg188" = Some 0
    && Event_sequence.owner db "agg188" = Some "ownerA"
    && Sqlite_store.event_latest_seq db "agg188" = Some 0
    && List.length
         (Sqlite_store.event_log_read db ~aggregate_id:"agg188"
            ~after:(-1) ())
       = 1
    && List.length
         (Sqlite_store.event_scan_type db
            ~type_:"synthetic.one")
       = 1);
  check "default embedded account/control/state seed"
    (Account_store.account_insert db (account_row "acct188a" 100L)
     = Ok ()
    && Account_store.control_insert db
         (control_row "a@synthetic.invalid" 100L)
       = Ok ());
  Account_state.set db
    { Account_state.active_account_id = Some "acct188a";
      active_org_id = Some "org188" };
  check "default embedded account_state get"
    (match Account_state.get db with
     | Some s -> s.Account_state.active_account_id = Some "acct188a"
     | None -> false);
  check "default embedded artifact/automation seed"
    (Artifact_automation_store.artifact_put db
       (artifact_row "art188a" 100L)
     = Ok ()
    && Artifact_automation_store.automation_put db
         (automation_row "aut188a" 100L)
       = Ok ());
  (* daemon up: the residual families route through it *)
  let _srv = start_server duck_path sock max_int in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock;
  check "daemon worktree create claim/replace/fk/remove"
    (Sqlite_store.worktree_create db ~project_id:"prj188"
       ~directory:"/tmp/wt188a" ~strategy:"git" ()
     = Ok true
    && Sqlite_store.worktree_create db ~project_id:"prj188"
         ~directory:"/tmp/wt188a" ~strategy:"other" ()
       = Ok false
    && Sqlite_store.worktree_create db ~project_id:"prj188"
         ~directory:"/tmp/wt188a" ~strategy:"other"
         ~replace:true ()
       = Ok true
    && Sqlite_store.worktree_create db ~project_id:"prj188"
         ~directory:"/tmp/wt188b" ~strategy:"git" ()
       = Ok true
    && is_error
         (Sqlite_store.worktree_create db
            ~project_id:"prj_missing" ~directory:"/tmp/wt188c" ())
    && raw_has sock "worktree" 1 "/tmp/wt188b"
    && Sqlite_store.worktree_remove db ~project_id:"prj188"
         ~directory:"/tmp/wt188b"
       = Ok true
    && Sqlite_store.worktree_remove db ~project_id:"prj188"
         ~directory:"/tmp/wt188b"
       = Ok false
    && (match
          Sqlite_store.worktree_find db ~project_id:"prj188"
            ~directory:"/tmp/wt188a"
        with
        | Ok (Some e) -> e.Sqlite_store.strategy = Some "other"
        | _ -> false));
  Workspace_store.upsert db
    { Duck_domain.ws_id = "ws188"; ws_provider = "remote";
      ws_binding = Some "bind188"; ws_created_at = 999L;
      ws_last_used_at = 200L };
  Workspace_store.upsert db
    { Duck_domain.ws_id = "ws188b"; ws_provider = "local";
      ws_binding = None; ws_created_at = 300L;
      ws_last_used_at = 300L };
  check "daemon workspace upsert preserves created/get/all"
    ((match Workspace_store.get db "ws188" with
      | Some r ->
          r.Duck_domain.ws_provider = "remote"
          && r.ws_created_at = 100L
          && r.ws_binding = Some "bind188"
      | None -> false)
    && List.length (Workspace_store.all db) = 2
    && raw_has sock "workspace" 0 "ws188b");
  Workspace_store.touch db "ws188";
  check "daemon workspace touch/remove"
    ((match Workspace_store.get db "ws188" with
      | Some r -> r.Duck_domain.ws_last_used_at > 200L
      | None -> false)
    && (Workspace_store.remove db "ws188b";
        Workspace_store.get db "ws188b" = None
        && not (raw_has sock "workspace" 0 "ws188b")));
  check "daemon event_sequence latest/owner/claim/release"
    (Event_sequence.latest_seq db "agg188" = Some 0
    && Event_sequence.owner db "agg188" = Some "ownerA"
    && not (Event_sequence.claim_owner db "agg188" "ownerB")
    && Event_sequence.claim_owner db "agg188" "ownerA"
    && not (Event_sequence.release_owner db "agg188" "ownerB")
    && Event_sequence.release_owner db "agg188" "ownerA"
    && Event_sequence.owner db "agg188" = None
    && Event_sequence.claim_owner db "agg188" "ownerB"
    && Event_sequence.owner db "agg188" = Some "ownerB"
    && Event_sequence.release_owner db "agg188" "ownerB");
  check "daemon event append owned/foreign/log/scan/latest"
    ((match
        Event_sequence.append db ~owner:"ownerA"
          ~aggregate_id:"agg188" ~type_:"synthetic.two"
          ~data:(Json.Object [ ("n", Json.Number "2") ]) ()
      with
      | Ok e -> e.Sqlite_store.seq = 1
      | Error _ -> false)
    && is_error
         (Event_sequence.append db ~owner:"ownerB"
            ~aggregate_id:"agg188" ~type_:"synthetic.bad"
            ~data:(Json.Object []) ())
    && (match
          Sqlite_store.event_append db ~aggregate_id:"agg188"
            ~type_:"synthetic.three" ~data:(Json.Object [])
        with
        | Ok e -> e.Sqlite_store.seq = 2
        | Error _ -> false)
    && Event_sequence.latest_seq db "agg188" = Some 2
    && Event_sequence.owner db "agg188" = Some "ownerA"
    && List.map
         (fun e -> e.Sqlite_store.seq)
         (Sqlite_store.event_log_read db ~aggregate_id:"agg188"
            ~after:0 ())
       = [ 1; 2 ]
    && List.length
         (Sqlite_store.event_scan_type db
            ~type_:"synthetic.two")
       = 1
    && raw_has sock "event" 4 "synthetic.three");
  check "daemon event_store insert fk/get/list/delete"
    (is_error
       (Event_store.insert db
          { Duck_domain.ev_id = "evt188bad";
            ev_aggregate_id = "agg_missing"; ev_seq = 0L;
            ev_created = 100L; ev_type = "synthetic.manual";
            ev_data = "{}" })
    && Event_store.insert db
         { Duck_domain.ev_id = "evt188manual";
           ev_aggregate_id = "agg188"; ev_seq = 99L;
           ev_created = 100L; ev_type = "synthetic.manual";
           ev_data = "{}" }
       = Ok ()
    && is_error
         (Event_store.insert db
            { Duck_domain.ev_id = "evt188manual";
              ev_aggregate_id = "agg188"; ev_seq = 100L;
              ev_created = 100L; ev_type = "synthetic.manual";
              ev_data = "{}" })
    && (match Event_store.get db "evt188manual" with
        | Some r -> r.Duck_domain.ev_seq = 99L
        | None -> false)
    && List.length (Event_store.list_by_aggregate db "agg188") = 4
    && Event_store.delete db "evt188manual" = Ok true
    && Event_store.delete db "evt188manual" = Ok false);
  check "daemon event_store delete_aggregate"
    (Event_sequence.claim_owner db "agg188c" "ownerA"
    && Event_store.insert db
         { Duck_domain.ev_id = "evt188c"; ev_aggregate_id = "agg188c";
           ev_seq = 0L; ev_created = 100L;
           ev_type = "synthetic.c"; ev_data = "{}" }
       = Ok ()
    && Event_store.delete_aggregate db "agg188c" = Ok 1
    && Event_store.list_by_aggregate db "agg188c" = []);
  check "daemon account insert dup/upsert/get/list"
    (is_error
       (Account_store.account_insert db (account_row "acct188a" 200L))
    && Account_store.account_insert db (account_row "acct188b" 200L)
       = Ok ()
    && Account_store.account_upsert db
         { (account_row "acct188b" 999L) with
           Duck_domain.ac_email = "b2@synthetic.invalid" }
       = Ok ()
    && (match Account_store.account_get db "acct188b" with
        | Some r ->
            r.Duck_domain.ac_created = 200L
            && r.ac_email = "b2@synthetic.invalid"
        | None -> false)
    && List.map
         (fun r -> r.Duck_domain.ac_id)
         (Account_store.account_list db)
       = [ "acct188a"; "acct188b" ]
    && raw_has sock "account" 0 "acct188b");
  check "daemon account_state set fk/get + account delete clears"
    (Account_state.set db
       { Account_state.active_account_id = Some "acct_missing";
         active_org_id = Some "org188" };
     (match Account_state.get db with
      | Some s ->
          s.Account_state.active_account_id = Some "acct188a"
      | None -> false)
    && Account_store.account_delete db "acct188a" = Ok true
    && (match Account_state.get db with
        | Some s ->
            s.Account_state.active_account_id = None
            && s.active_org_id = Some "org188"
        | None -> false)
    && Account_store.account_get db "acct188a" = None);
  Account_state.set db
    { Account_state.active_account_id = Some "acct188b";
      active_org_id = Some "org188" };
  check "daemon account_state set/clear"
    ((match Account_state.get db with
      | Some s ->
          s.Account_state.active_account_id = Some "acct188b"
      | None -> false)
    && (Account_state.clear db; Account_state.get db = None));
  check "daemon control insert dup/upsert/set_active/list/delete"
    (is_error
       (Account_store.control_insert db
          (control_row "a@synthetic.invalid" 200L))
    && Account_store.control_insert db
         (control_row "b@synthetic.invalid" 200L)
       = Ok ()
    && Account_store.control_upsert db
         { (control_row "b@synthetic.invalid" 999L) with
           Duck_domain.ca_access_token = "synthetic-access-2" }
       = Ok ()
    && (match
          Account_store.control_get db "b@synthetic.invalid"
            "https://synthetic.invalid"
        with
        | Some r -> r.Duck_domain.ca_created = 200L
        | None -> false)
    && Account_store.control_set_active db "b@synthetic.invalid"
         "https://synthetic.invalid"
       = Ok true
    && Account_store.control_set_active db "missing@synthetic.invalid"
         "https://synthetic.invalid"
       = Ok false
    && List.map
         (fun r -> (r.Duck_domain.ca_email, r.ca_active))
         (Account_store.control_list db)
       = [ ("a@synthetic.invalid", 0L);
           ("b@synthetic.invalid", 1L) ]
    && Account_store.control_delete db "a@synthetic.invalid"
         "https://synthetic.invalid"
       = Ok true
    && Account_store.control_delete db "a@synthetic.invalid"
         "https://synthetic.invalid"
       = Ok false);
  check "daemon artifact put replace/list order/delete"
    (Artifact_automation_store.artifact_put db
       (artifact_row "art188b" 300L)
     = Ok ()
    && Artifact_automation_store.artifact_put db
         { (artifact_row "art188a" 200L) with
           Duck_domain.art_title = "art188a-v2" }
       = Ok ()
    && List.map
         (fun r -> r.Duck_domain.art_id)
         (Artifact_automation_store.artifact_list db)
       = [ "art188b"; "art188a" ]
    && raw_has sock "artifact" 0 "art188b"
    && Artifact_automation_store.artifact_delete db "art188b"
       = Ok true
    && Artifact_automation_store.artifact_delete db "art188b"
       = Ok false);
  check "daemon automation put/list order/delete"
    (Artifact_automation_store.automation_put db
       (automation_row "aut188b" 50L)
     = Ok ()
    && List.map
         (fun r -> r.Duck_domain.aut_id)
         (Artifact_automation_store.automation_list db)
       = [ "aut188b"; "aut188a" ]
    && raw_has sock "automation" 0 "aut188b"
    && Artifact_automation_store.automation_delete db "aut188b"
       = Ok true
    && Artifact_automation_store.automation_delete db "aut188b"
       = Ok false);
  (* concurrency: shared connection serialises the families *)
  let errors = ref 0 in
  let threads =
    List.init 8 (fun i ->
        Thread.create
          (fun () ->
            for _ = 1 to 10 do
              if Workspace_store.get db "ws188" = None then
                incr errors;
              if Event_sequence.latest_seq db "agg188" <> Some 2
              then incr errors;
              if Account_store.account_list db = [] then
                incr errors;
              if Artifact_automation_store.artifact_list db = []
              then incr errors;
              if
                not
                  (Event_sequence.claim_owner db
                     ("agg188t" ^ string_of_int i) "ownerT")
              then incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "daemon 8-thread residual families" (!errors = 0);
  (* unreachable: explicit shapes, no embedded fallback *)
  Kv.daemon_disconnect ();
  let before = read_file duck_path in
  Unix.putenv "OPENCODE_DUCK_DAEMON"
    (Filename.concat dir "nope.sock");
  check "unreachable worktree create/remove refused"
    (is_error
       (Sqlite_store.worktree_create db ~project_id:"prj188"
          ~directory:"/tmp/wt188evil" ())
    && is_error
         (Sqlite_store.worktree_remove db ~project_id:"prj188"
            ~directory:"/tmp/wt188a"));
  Workspace_store.upsert db
    { Duck_domain.ws_id = "ws188"; ws_provider = "evil";
      ws_binding = None; ws_created_at = 1L;
      ws_last_used_at = 1L };
  Workspace_store.touch db "ws188";
  Workspace_store.remove db "ws188";
  check "unreachable workspace shapes"
    (Workspace_store.get db "ws188" = None
    && Workspace_store.all db = []);
  check "unreachable event/event_sequence shapes"
    (Event_sequence.latest_seq db "agg188" = None
    && Event_sequence.owner db "agg188" = None
    && not (Event_sequence.claim_owner db "agg188" "ownerEvil")
    && not (Event_sequence.release_owner db "agg188" "ownerA")
    && is_error
         (Event_sequence.append db ~aggregate_id:"agg188"
            ~type_:"synthetic.evil" ~data:(Json.Object []) ())
    && Sqlite_store.event_latest_seq db "agg188" = None
    && Sqlite_store.event_log_read db ~aggregate_id:"agg188"
         ~after:(-1) ()
       = []
    && Sqlite_store.event_scan_type db ~type_:"synthetic.one"
       = []);
  check "unreachable event_store shapes"
    (is_error
       (Event_store.insert db
          { Duck_domain.ev_id = "evt188evil";
            ev_aggregate_id = "agg188"; ev_seq = 1000L;
            ev_created = 100L; ev_type = "synthetic.evil";
            ev_data = "{}" })
    && Event_store.get db "evt188evil" = None
    && Event_store.list_by_aggregate db "agg188" = []
    && is_error (Event_store.delete db "evt188evil")
    && is_error (Event_store.delete_aggregate db "agg188"));
  check "unreachable account/control/state shapes"
    (is_error
       (Account_store.account_insert db (account_row "acct188evil" 1L))
    && is_error
         (Account_store.account_upsert db
            (account_row "acct188b" 1L))
    && Account_store.account_get db "acct188b" = None
    && Account_store.account_list db = []
    && is_error (Account_store.account_delete db "acct188b")
    && is_error
         (Account_store.control_insert db
            (control_row "evil@synthetic.invalid" 1L))
    && Account_store.control_get db "b@synthetic.invalid"
         "https://synthetic.invalid"
       = None
    && Account_store.control_list db = []
    && is_error
         (Account_store.control_set_active db
            "b@synthetic.invalid" "https://synthetic.invalid")
    && is_error
         (Account_store.control_delete db "b@synthetic.invalid"
            "https://synthetic.invalid"));
  Account_state.set db
    { Account_state.active_account_id = Some "acct188b";
      active_org_id = Some "orgEvil" };
  Account_state.clear db;
  check "unreachable account_state get None"
    (Account_state.get db = None);
  check "unreachable artifact/automation shapes"
    (is_error
       (Artifact_automation_store.artifact_put db
          (artifact_row "art188evil" 999L))
    && Artifact_automation_store.artifact_list db = []
    && is_error
         (Artifact_automation_store.artifact_delete db "art188a")
    && is_error
         (Artifact_automation_store.automation_put db
            (automation_row "aut188evil" 999L))
    && Artifact_automation_store.automation_list db = []
    && is_error
         (Artifact_automation_store.automation_delete db "aut188a"));
  check "unreachable writes never touched embedded file"
    (read_file duck_path = before);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after unreachable"
    ((match Workspace_store.get db "ws188" with
      | Some r -> r.Duck_domain.ws_provider = "remote"
      | None -> false)
    && Event_sequence.latest_seq db "agg188" = Some 2
    && Event_sequence.owner db "agg188" = Some "ownerA"
    && Account_store.account_get db "acct188b" <> None
    && Account_store.account_get db "acct188evil" = None
    && List.length (Artifact_automation_store.artifact_list db) = 1
    && List.length (Artifact_automation_store.automation_list db)
       = 1
    && (match
          Sqlite_store.worktree_find db ~project_id:"prj188"
            ~directory:"/tmp/wt188a"
        with
        | Ok (Some _) -> true
        | _ -> false));
  (* wrong-db daemon refused, never written *)
  let wrong_sock = Filename.concat dir "wrong.sock" in
  let _srvw =
    start_server (Filename.concat dir "wrong.duck") wrong_sock
      max_int
  in
  Unix.putenv "OPENCODE_DUCK_DAEMON" wrong_sock;
  Workspace_store.upsert db
    { Duck_domain.ws_id = "ws188wrong"; ws_provider = "evil";
      ws_binding = None; ws_created_at = 1L;
      ws_last_used_at = 1L };
  check "wrong-db residual families refused"
    (is_error
       (Sqlite_store.worktree_create db ~project_id:"prj188"
          ~directory:"/tmp/wt188wrong" ())
    && Workspace_store.get db "ws188" = None
    && Event_sequence.latest_seq db "agg188" = None
    && not (Event_sequence.claim_owner db "agg188wrong" "ownerW")
    && is_error
         (Event_sequence.append db ~aggregate_id:"agg188wrong"
            ~type_:"synthetic.wrong" ~data:(Json.Object []) ())
    && is_error
         (Account_store.account_insert db
            (account_row "acct188wrong" 1L))
    && Account_store.account_list db = []
    && is_error
         (Artifact_automation_store.artifact_put db
            (artifact_row "art188wrong" 1L))
    && Artifact_automation_store.automation_list db = []);
  check "wrong-db writes never landed"
    (not (raw_has wrong_sock "workspace" 0 "ws188wrong")
    && not (raw_has wrong_sock "worktree" 1 "/tmp/wt188wrong")
    && not (raw_has wrong_sock "account" 0 "acct188wrong")
    && not (raw_has wrong_sock "artifact" 0 "art188wrong")
    && not (raw_has wrong_sock "event_sequence" 0 "agg188wrong"));
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after wrong-db"
    (Workspace_store.get db "ws188" <> None
    && Event_sequence.latest_seq db "agg188wrong" = None);
  (* restart reconnect on a fresh store *)
  let store3_path = Filename.concat dir "three.db" in
  let duck3_path = store3_path ^ ".duck" in
  let sock3 = Filename.concat dir "duck3.sock" in
  let db3 =
    match Sqlite_store.open_store store3_path with
    | Ok db -> db
    | Error _ -> failwith "open_store3"
  in
  ignore
    (Sqlite_store.upsert_project db3 ~id:"prj188" ~worktree:dir ());
  let _srv3 = start_server duck3_path sock3 1 in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock3;
  check "second daemon worktree create"
    (Sqlite_store.worktree_create db3 ~project_id:"prj188"
       ~directory:"/tmp/wt188three" ~strategy:"git" ()
     = Ok true);
  Kv.daemon_disconnect ();
  check "first daemon exits after its one client"
    (wait_for (fun () -> not (Sys.file_exists sock3)));
  let _srv4 = start_server duck3_path sock3 max_int in
  check "reconnect to restarted daemon"
    (match
       Sqlite_store.worktree_list db3 ~project_id:"prj188"
     with
     | Ok [ e ] -> e.Sqlite_store.directory = "/tmp/wt188three"
     | _ -> false);
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
