(* /connect executor: the effects behind dialog-integration.tsx
   (beginKey/beginOAuth/beginExternal/CommandStarting, OAuthAuto /
   CommandPending 500ms polling, OAuthCode/OAuthAuto paste
   completion, manageConnections activate/rename/delete,
   connected() toast + sync). Tui_app stays pure and emits
   actions; this module performs them through the same
   Auth_login.client the CLI auth flow uses (console device flow,
   Oauth_exec providers, command attempts) and feeds attempts,
   command output and errors back through the set_connect_*
   setters. The wiring loop calls [poll] on a 500ms wake while
   [polling] holds; closing the subview cancels the attempt
   (onCleanup), a settled attempt is not cancelled. *)

type env = {
  client : Auth_login.client;
  integrations : unit -> Connect.integration list;
  open_url : string -> (unit, string) result;
  copy : string -> bool;
  rename_credential : string -> string -> (unit, string) result;
  remove_credential : string -> (unit, string) result;
  activate_credential : string -> (unit, string) result;
  (* app.tsx provider.connect onConnected -> openAfterSignIn model
     picker; None closes the dialog (connected()). *)
  on_connected : (string -> Tui_app.state -> Tui_app.state) option;
  now_ms : unit -> int;
}

type pending = {
  integration_id : string;
  attempt_id : string;
  expires_ms : int;
  command : bool;
  mode_code : bool; (* OAuthCode: no status poll, complete settles *)
}

type t = {
  env : env;
  mutable on_connected_override :
    (string -> Tui_app.state -> Tui_app.state) option option;
  mutable pending : pending option;
  mutable answers : (string * string * (string * Json.t) list) option;
  mutable before_ids : string list;
  mutable integration_name : string option;
  mutable go_pending : pending option;
  mutable go_waiting : bool;
      (* dialogs/go_upsell.rs start(): the opencode device
         method is not in the catalog yet; the poll retries *)
}

let create env =
  {
    env;
    on_connected_override = None;
    pending = None;
    answers = None;
    before_ids = [];
    integration_name = None;
    go_pending = None;
    go_waiting = false;
  }

let integrations t = t.env.integrations ()

(* Entry points differ: provider.connect/model dialog return to
   the model picker, MCP sign-in returns to DialogMcp, the prompt
   warning just closes. The caller sets the return per entry. *)
let set_on_connected t on_connected =
  t.on_connected_override <- Some on_connected
let polling t = t.pending <> None || t.go_pending <> None || t.go_waiting

let toast state variant message =
  Tui_app.show_toast state (Tui_screens.toast_make ~variant message)

let toast_error state message =
  toast state Tui_screens.Toast_error message

let refresh t state = Tui_app.set_integrations state (integrations t)

let credential_ids integration =
  Connect.credential_connections integration
  |> List.filter_map (function
       | Auth_models.Credential_connection { id; _ } -> Some id
       | Auth_models.Env_connection _ -> None)

let find_integration t id =
  List.find_opt (fun item -> item.Connect.id = id) (integrations t)

(* dialogs/integration connected(): the toast baseline is the
   integration captured when its method was picked
   (Connect.snapshot_of, carried on the state through the form
   and the key prompt), not the catalog as it stands when the
   attempt starts or the key is submitted -- a credential
   another client adds meanwhile is the first "new" one, and a
   rename meanwhile does not rename the toast. Without a
   captured snapshot for this integration (an action driven
   without the dialog), the current catalog is the baseline. *)
let capture_baseline t state integration_id =
  match state.Tui_app.connect_snapshot with
  | Some snapshot when snapshot.Connect.snapshot_id = integration_id ->
      t.before_ids <- snapshot.Connect.snapshot_before_ids;
      t.integration_name <- Some snapshot.Connect.snapshot_name
  | _ -> (
      match find_integration t integration_id with
      | Some item ->
          t.before_ids <- credential_ids item;
          t.integration_name <- Some item.Connect.name
      | None ->
          t.before_ids <- [];
          t.integration_name <- None)

(* connected(): invalidate + sync integration/model/provider
   (here: refresh the integration snapshot the dialog and model
   picker read), toast who signed in, then onConnected or clear. *)
let connected t state integration_id =
  t.pending <- None;
  t.answers <- None;
  let state = refresh t state in
  let updated = find_integration t integration_id in
  let name =
    match t.integration_name with
    | Some name -> name
    | None -> (
        match updated with Some item -> item.Connect.name | None -> "")
  in
  let message =
    Connect.connected_toast ~integration_name:name
      ~before_ids:t.before_ids ~updated
  in
  let state =
    toast (Tui_app.close_connect state) Tui_screens.Toast_success message
  in
  match
    match t.on_connected_override with
    | Some override -> override
    | None -> t.env.on_connected
  with
  | Some on_connected -> on_connected integration_id state
  | None -> state

let fail_close t state message =
  t.pending <- None;
  toast_error (Tui_app.close_connect state) message

let attempt_of_auth (attempt : Auth_login.attempt) : Connect.attempt =
  {
    Connect.attempt_id = attempt.attempt_id;
    url = attempt.url;
    instructions = attempt.instructions;
    notice = attempt.notice;
    mode = (if attempt.mode = "code" then `Code else `Auto);
    paste = attempt.paste;
    expires_ms = attempt.expires_ms;
  }

(* openMethod dispatch. [answer] is Some when a form was answered
   (even all-skipped), None for a direct method selection. *)
let start_method t state ~integration_id ~method_id ~answer =
  let integration = find_integration t integration_id in
  capture_baseline t state integration_id;
  (* The action id may carry an occurrence suffix when several
     choices share the method value; the wire id is the base. *)
  let method_id, method_ =
    match integration with
    | None -> (method_id, None)
    | Some item ->
        let members = Connect.members item (integrations t) in
        let base, choice =
          Connect.choice_of_method_action_id
            (Connect.choices members) method_id
        in
        (base, Option.map (fun choice -> choice.Connect.method_) choice)
  in
  match method_ with
  | Some (Auth_login.Key_method _) ->
      (* KeyMethod view is open; stash the form answer for submit. *)
      t.answers <-
        Some (integration_id, method_id, Option.value answer ~default:[]);
      state
  | Some (Auth_login.Command_method _) -> (
      match
        t.env.client.Auth_login.command_connect ~integration_id ~method_id
      with
      | Ok started ->
          t.pending <-
            Some
              {
                integration_id;
                attempt_id = started.command_attempt_id;
                expires_ms = started.command_expires_ms;
                command = true;
                mode_code = false;
              };
          Tui_app.set_connect_command_output state ~output:""
            ~message:Connect.waiting_command
      | Error message -> fail_close t state message)
  | Some (Auth_login.External_method _) -> (
      (* ClaudeAgentSetup check (2.7): connecting again is what
         makes the server check `claude` again. Preserve the
         replaced credential's label, drop the replaced
         credentials after saving the new one, and stay on the
         setup step with the problem instead of a connected
         toast while the active account still reports one. *)
      let claude = integration_id = Connect.claude_agent_id in
      let previous =
        if claude then
          match integration with
          | Some item ->
              Connect.credential_connections item
              |> List.filter_map (function
                   | Auth_models.Credential_connection { id; label; _ } ->
                       Some (id, label)
                   | Auth_models.Env_connection _ -> None)
          | None -> []
        else []
      in
      let label =
        match previous with (_, label) :: _ -> Some label | [] -> None
      in
      match
        t.env.client.Auth_login.connect_external ~integration_id ~method_id
          ~answer ~label
      with
      | Ok () ->
          if not claude then connected t state integration_id
          else begin
            List.iter
              (fun (id, _) ->
                ignore (t.env.remove_credential id))
              previous;
            let state = refresh t state in
            match
              Option.bind (find_integration t integration_id)
                Connect.claude_problem
            with
            | Some problem ->
                Tui_app.set_connect_claude_problem state problem
            | None -> connected t state integration_id
          end
      | Error message ->
          if claude then
            Tui_app.set_connect_claude_problem state message
          else fail_close t state message)
  | Some (Auth_login.OAuth_method _) | None -> (
      (* Unknown method ids still go to the client: identity and
         plugin methods may not be in the snapshot list. *)
      match
        t.env.client.Auth_login.oauth_connect ~integration_id ~method_id
          ~answer ~label:None
      with
      | Ok attempt ->
          t.pending <-
            Some
              {
                integration_id;
                attempt_id = attempt.attempt_id;
                expires_ms = attempt.expires_ms;
                command = false;
                mode_code = attempt.mode = "code";
              };
          Tui_app.set_connect_attempt state (attempt_of_auth attempt)
      | Error message -> fail_close t state message)
  | Some (Auth_login.Env_method _) -> state

(* Rename success reopens manageConnections fresh (selected
   resets to add/first); activate and delete keep the reactive
   DialogSelect alive, so selection/filter/scroll are preserved
   (preserveSelection, clamped when the row was deleted). *)
let reopen_accounts ?(preserve = false) t state integration_id =
  let prior =
    match state.Tui_app.connect_view with
    | Some (Tui_app.Connect_accounts { dialog; _ }) when preserve ->
        Some dialog
    | _ -> None
  in
  let state = refresh t state in
  match find_integration t integration_id with
  | Some integration -> (
      match prior with
      | Some dialog ->
          let selected =
            match Tui_dialog.selected_option dialog with
            | Some item -> item.Tui_dialog.value
            | None -> "add"
          in
          Tui_app.open_connect_accounts_preserving state integration
            ~selected ~selected_index:dialog.Tui_dialog.selected
            ~filter:dialog.Tui_dialog.filter
            ~scroll_offset:dialog.Tui_dialog.scroll_offset
      | None -> Tui_app.open_connect_accounts state integration)
  | None -> Tui_app.close_connect state

let integration_of_credential t credential_id =
  integrations t
  |> List.find_opt (fun item ->
         List.mem credential_id (credential_ids item))

(* dialogs/integration manage(): the accounts dialog holds every
   member's accounts under the parent row (claude-agent under
   anthropic), and remove/rename/activate settle against that
   member list -- the last-account count, the disconnected name
   (members[0]), and the reopened dialog are the parent's, not
   the credential owner's. The open view carries the parent id;
   the credential lookup is only a fallback without one. *)
let parent_integration t state credential_id =
  let parent_id =
    match state.Tui_app.connect_view with
    | Some (Tui_app.Connect_accounts { integration_id; _ }) ->
        Some integration_id
    | Some (Tui_app.Connect_rename_account { integration_id; _ }) ->
        Some integration_id
    | _ -> None
  in
  match Option.bind parent_id (find_integration t) with
  | Some _ as parent -> parent
  | None -> integration_of_credential t credential_id

(* dialogs/go_upsell.rs Connect: subscribe starts the
   opencode integration's device OAuth (form defaults as the
   answer), polls it, and on completion syncs and finishes
   on the first allowed Go model. An already-valid sign-in
   syncs and finishes without a new attempt; a failed start
   or poll toasts and closes; closing cancels the attempt. *)
let go_panel_open state =
  match state.Tui_app.panel with
  | Some (Tui_app.Go_upsell_connect, _) -> true
  | _ -> false

let go_fail t state message =
  t.go_pending <- None;
  t.go_waiting <- false;
  (* Lite builds cut OAuth sign-in (lite10) or the console
     device flow may be absent: subscribe already opened the Go
     page in the browser (wiring), so this is guidance, not an
     error -- an error toast on dialog close reads as a crash
     (user bug 2026-12-24, Windows lite16/10). *)
  let contains needle =
    let nlen = String.length needle and hlen = String.length message in
    let rec go i =
      i + nlen <= hlen
      && (String.sub message i nlen = needle || go (i + 1))
    in
    go 0
  in
  if contains "not included in this lite" then
    toast (Tui_app.close_dialog state) Tui_screens.Toast_info
      "OpenCode Go opened in your browser. This lite build \
       signs in with an API key: use /connect, or the full \
       build for OAuth sign-in."
  else toast_error (Tui_app.close_dialog state) message

let go_sync t state ~announce ~invalid =
  let state = refresh t state in
  match find_integration t "opencode" with
  | Some item when Connect.go_connect_valid item ->
      let state =
        if announce then
          toast state Tui_screens.Toast_success
            ("Connected " ^ item.Connect.name)
        else state
      in
      Tui_app.go_finish state
  | _ -> invalid state

let rec go_start_oauth t state fields =
  match
    t.env.client.Auth_login.oauth_connect ~integration_id:"opencode"
      ~method_id:"device" ~answer:(Connect.go_form_answer fields)
      ~label:None
  with
  | Ok attempt ->
      t.go_pending <-
        Some
          {
            integration_id = "opencode";
            attempt_id = attempt.attempt_id;
            expires_ms = attempt.expires_ms;
            command = false;
            mode_code = false;
          };
      Tui_app.set_go_attempt state
        (Some
           {
             Tui_screens.go_url = attempt.url;
             go_instructions = Some attempt.instructions;
           })
  | Error message -> go_fail t state message

and go_start t state =
  match find_integration t "opencode" with
  | Some item -> (
      let device =
        List.find_map
          (function
            | Auth_login.OAuth_method { id = "device"; label; form } ->
                Some (label, Option.value form ~default:[])
            | _ -> None)
          item.Connect.methods
      in
      match device with
      | None ->
          t.go_waiting <- true;
          state
      | Some (label, fields) ->
          t.go_waiting <- false;
          let state =
            if state.Tui_app.go_connect_title = label then state
            else Tui_app.open_go_upsell_connect ~title:label state
          in
          if Connect.go_connect_valid item then
            go_sync t state ~announce:false
              ~invalid:(fun state -> go_start_oauth t state fields)
          else go_start_oauth t state fields)
  | None ->
      t.go_waiting <- true;
      state

let go_cancel t =
  (match t.go_pending with
   | Some pending ->
       t.env.client.Auth_login.oauth_cancel
         ~integration_id:"opencode" ~attempt_id:pending.attempt_id
   | None -> ());
  t.go_pending <- None;
  t.go_waiting <- false

let handle t state (action : Tui_app.action) =
  match action with
  | Tui_app.Connect_method_selected (integration_id, method_id) ->
      start_method t state ~integration_id ~method_id ~answer:None
  | Tui_app.Connect_form_answer (integration_id, method_id, answers) ->
      start_method t state ~integration_id ~method_id
        ~answer:(Some answers)
  | Tui_app.Connect_key_submit (integration_id, key) -> (
      let answer =
        match t.answers with
        | Some (id, _method, answers) when id = integration_id ->
            Some answers
        | _ -> None
      in
      capture_baseline t state integration_id;
      match
        t.env.client.Auth_login.connect_key ~integration_id ~key ~answer
      with
      | Ok () -> connected t state integration_id
      | Error message -> Tui_app.set_connect_error state message)
  | Tui_app.Connect_oauth_complete (integration_id, code) -> (
      match t.pending with
      | None -> state
      | Some pending -> (
          match
            t.env.client.Auth_login.oauth_complete ~integration_id
              ~attempt_id:pending.attempt_id ~code
          with
          | Ok () ->
              if pending.mode_code then connected t state integration_id
              else state (* paste: the poll settles *)
          | Error message -> Tui_app.set_connect_error state message))
  | Tui_app.Connect_oauth_open url -> (
      let in_form =
        match state.Tui_app.connect_view with
        | Some (Tui_app.Connect_form _) -> true
        | _ -> false
      in
      let in_accounts =
        match state.Tui_app.connect_view with
        | Some (Tui_app.Connect_accounts _) -> true
        | _ -> false
      in
      match t.env.open_url url with
      | Ok () ->
          if in_form then Tui_app.set_connect_external_opened state true
          else state
      | Error message ->
          if in_form then
            (* externalAnswer: opened stays false, retry offered *)
            Tui_app.set_connect_external_opened state false
          else if in_accounts then toast_error state message
          else toast_error state Connect.could_not_open_browser)
  | Tui_app.Connect_oauth_copy value ->
      if t.env.copy value then
        toast state Tui_screens.Toast_info Connect.copied_to_clipboard
      else toast_error state "Failed to copy to clipboard"
  | Tui_app.Connect_account_activate credential_id -> (
      let integration_id =
        Option.map
          (fun item -> item.Connect.id)
          (parent_integration t state credential_id)
      in
      match t.env.activate_credential credential_id with
      | Ok () -> (
          match integration_id with
          | Some id -> reopen_accounts ~preserve:true t state id
          | None -> refresh t state)
      | Error message -> toast_error state message)
  | Tui_app.Connect_account_rename (credential_id, label) -> (
      let integration = parent_integration t state credential_id in
      match t.env.rename_credential credential_id label with
      | Ok () -> (
          match integration with
          | Some item -> reopen_accounts t state item.Connect.id
          | None -> refresh t state)
      | Error message ->
          (* the rename prompt is still open (submit does not
             close it): toast over it, entered text and cursor
             survive for a retry *)
          toast_error state message)
  | Tui_app.Connect_account_delete credential_id -> (
      let integration = parent_integration t state credential_id in
      let identity, count, name =
        match integration with
        | Some item ->
            let members = Connect.members item (integrations t) in
            let accounts = Connect.accounts members in
            let identity =
              match
                List.find_opt
                  (fun account ->
                    account.Connect.credential_id = credential_id)
                  accounts
              with
              | Some account -> account.Connect.identity
              | None -> None
            in
            (identity, List.length accounts, item.Connect.name)
        | None -> (None, 0, "")
      in
      match t.env.remove_credential credential_id with
      | Ok () ->
          (* dialogs/integration remove(): the final account is
             exactly one -- `list.len() == 1` over the members'
             credentials (TS credentials().length === 1). Zero
             left (the row already gone from the catalog) is not
             final: no disconnected toast, the manage dialog
             stays. *)
          if count = 1 then
            toast
              (refresh t (Tui_app.close_connect state))
              Tui_screens.Toast_success
              (Connect.disconnected_toast ~integration_name:name ~identity)
          else (
            match integration with
            | Some item ->
                reopen_accounts ~preserve:true t state item.Connect.id
            | None -> refresh t state)
      | Error message -> (
          let state = toast_error state message in
          match integration with
          | Some item ->
              reopen_accounts ~preserve:true t state item.Connect.id
          | None -> state))
  | Tui_app.Go_upsell_action "subscribe" -> go_start t state
  | Tui_app.Go_connect_cancel ->
      go_cancel t;
      state
  | _ -> state

let cancel t pending =
  if pending.command then
    t.env.client.Auth_login.command_cancel
      ~integration_id:pending.integration_id
      ~attempt_id:pending.attempt_id
  else
    t.env.client.Auth_login.oauth_cancel
      ~integration_id:pending.integration_id
      ~attempt_id:pending.attempt_id

let is_not_found message =
  let lower = String.lowercase_ascii message in
  let contains needle =
    let nlen = String.length needle and hlen = String.length lower in
    let rec go i =
      i + nlen <= hlen
      && (String.sub lower i nlen = needle || go (i + 1))
    in
    go 0
  in
  contains "integrationnotfound" || contains "integration not found"

(* One 500ms poll tick. Returns the next state and whether the
   wiring loop should keep waking. *)
let poll_connect t state =
  match t.pending with
  | None -> (state, false)
  | Some pending ->
      if state.Tui_app.connect_view = None then (
        (* dialog closed under the attempt: onCleanup cancels *)
        cancel t pending;
        t.pending <- None;
        (state, false))
      else if pending.mode_code then (state, true)
      else if pending.command then
        match
          t.env.client.Auth_login.command_status
            ~integration_id:pending.integration_id
            ~attempt_id:pending.attempt_id
        with
        | Ok (Auth_login.Command_pending output) ->
            ( Tui_app.set_connect_command_output state
                ~output:(Connect.command_output_text output)
                ~message:Connect.waiting_command,
              true )
        | Ok Auth_login.Command_complete ->
            (connected t state pending.integration_id, false)
        | Ok (Auth_login.Command_failed message) ->
            (fail_close t state message, false)
        | Ok Auth_login.Command_expired ->
            (fail_close t state Connect.authentication_expired, false)
        | Error message ->
            if is_not_found message && t.env.now_ms () < pending.expires_ms
            then (state, true)
            else (
              cancel t pending;
              (fail_close t state message, false))
      else
        match
          t.env.client.Auth_login.oauth_status
            ~integration_id:pending.integration_id
            ~attempt_id:pending.attempt_id
        with
        | Ok Auth_login.Pending -> (state, true)
        | Ok Auth_login.Complete ->
            (connected t state pending.integration_id, false)
        | Ok (Auth_login.Failed message) ->
            (fail_close t state message, false)
        | Ok Auth_login.Expired ->
            (fail_close t state Connect.authorization_expired, false)
        | Error message ->
            if is_not_found message && t.env.now_ms () < pending.expires_ms
            then (state, true)
            else (
              cancel t pending;
              (fail_close t state message, false))

(* One 500ms go-connect poll tick, beside the connect poll:
   a waiting start retries until the device method lands, a
   pending attempt polls, closing the panel cancels it. *)
let poll_go t state =
  if t.go_waiting then
    if not (go_panel_open state) then (
      t.go_waiting <- false;
      (state, false))
    else
      let state = go_start t state in
      (state, polling t)
  else
    match t.go_pending with
    | None -> (state, false)
    | Some pending ->
        if not (go_panel_open state) then (
          go_cancel t;
          (state, false))
        else
          match
            t.env.client.Auth_login.oauth_status
              ~integration_id:"opencode"
              ~attempt_id:pending.attempt_id
          with
          | Ok Auth_login.Pending -> (state, true)
          | Ok Auth_login.Complete ->
              t.go_pending <- None;
              ( go_sync t state ~announce:true
                  ~invalid:(fun state -> Tui_app.close_dialog state),
                false )
          | Ok (Auth_login.Failed message) ->
              (go_fail t state message, false)
          | Ok Auth_login.Expired ->
              (go_fail t state Connect.authorization_expired, false)
          | Error message ->
              (* dialogs/go_upsell.rs Connect::poll has no
                 unloaded() arm: that not-found retry belongs to
                 dialogs/integration's general attempt, whose
                 integration may be missing while plugins reload.
                 The Go connect settles on every status error --
                 toast and close, and no cancel, settled being
                 set before fail. *)
              (go_fail t state message, false)

let poll t state =
  let state, go_active = poll_go t state in
  let state, connect_active = poll_connect t state in
  (state, go_active || connect_active)
