(* par575: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   palette,settings,variant,agent,theme_list}.rs,
   dialogs/integration/{mod,form}.rs;
   packages/cli-rs/crates/ui/src/{palette,select,fuzzy}.rs;
   packages/cli-rs/crates/local/src/model_pref.rs).

   Gap fixed: account actions on a listed-under member lost the
   parent row. Claude Agent is listed under Anthropic
   (integration/mod.rs LISTED_UNDER), so Anthropic's manage
   dialog holds both members' accounts and its remove/rename/
   activate settle against the whole member list: remove()
   counts all_credentials(&current) across members and toasts
   "Disconnected {members[0].name}" only for the last one,
   rename() reopens manage(&flow, members, choices), and
   choose() activate reloads the same manage list. The replica
   executor re-derived the integration from the credential id
   alone, landing on claude-agent itself: deleting the Claude
   login while an Anthropic key remained closed the dialog with
   "Disconnected Claude Agent", and rename/activate reopened a
   Claude-Agent-only accounts dialog. The state already carries
   the parent integration id (Connect_accounts /
   Connect_rename_account); the executor now settles against it,
   falling back to the credential lookup only without one. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par575: " ^ name)

let contains haystack needle =
  let rec go i =
    i + String.length needle <= String.length haystack
    && (String.sub haystack i (String.length needle) = needle || go (i + 1))
  in
  needle = "" || go 0

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"m" ~provider:"p" ~directory:"/tmp"
    ~color_enabled:false session

let enter = `Key (`ASCII 'M', [ `Ctrl ])

let credential id label =
  Auth_models.Credential_connection
    { id; label; method_name = "oauth"; status = None; identity = None }

let oauth id label = Auth_login.OAuth_method { id; label; form = None }

let key label = Auth_login.Key_method { label; form = None }

let anthropic connections =
  Connect.integration ~id:"anthropic" ~name:"Anthropic"
    ~methods:[ key (Some "API key") ] ~connections ()

let claude_agent connections =
  Connect.integration ~id:"claude-agent" ~name:"Claude Agent"
    ~methods:[ oauth "browser" "Browser" ] ~connections ()

(* --- pins: the listed-under row itself (integration/mod.rs
       sorted/list_options: claude-agent hidden under anthropic,
       the row summarizes both members' connections) --- *)

let () =
  let integrations =
    [
      anthropic [ credential "cred-a" "Anthropic key" ];
      claude_agent [ credential "cred-c" "Claude login" ];
    ]
  in
  let rows = Connect.rows integrations in
  check "claude-agent has no own row"
    (List.map (fun (row : Connect.row) -> row.value) rows = [ "anthropic" ]);
  let row = List.hd rows in
  check "row summarizes member connections" (row.footer = Some "2 connections");
  check "row gutter check" row.gutter_check;
  check "row opens manage" (row.action = `Manage);
  check "row search names the member"
    (contains row.search_text "claude-agent"
    && contains row.search_text "Claude Agent")

(* --- executor over a mutating mock --- *)

type mock = { mutable integrations : Connect.integration list }

let map_connections mock f =
  mock.integrations <-
    List.map
      (fun (item : Connect.integration) ->
        { item with connections = f item.connections })
      mock.integrations

let executor_of mock =
  let client : Auth_login.client =
    {
      load_integrations =
        (fun () -> Ok (List.map Connect.to_auth_login mock.integrations));
      wellknown_add = (fun _ -> Ok ());
      connect_key = (fun ~integration_id:_ ~key:_ ~answer:_ -> Ok ());
      connect_external = (fun ~integration_id:_ ~method_id:_ ~answer:_ -> Ok ());
      oauth_connect =
        (fun ~integration_id:_ ~method_id:_ ~answer:_ ~label:_ ->
          Error "unused");
      oauth_status = (fun ~integration_id:_ ~attempt_id:_ -> Ok Auth_login.Pending);
      oauth_complete = (fun ~integration_id:_ ~attempt_id:_ ~code:_ -> Ok ());
      oauth_cancel = (fun ~integration_id:_ ~attempt_id:_ -> ());
      command_connect =
        (fun ~integration_id:_ ~method_id:_ -> Error "unused");
      command_status =
        (fun ~integration_id:_ ~attempt_id:_ ->
          Ok (Auth_login.Command_pending None));
      command_cancel = (fun ~integration_id:_ ~attempt_id:_ -> ());
      select_integration = (fun _ -> Error "unused");
      select_method = (fun _ -> Error "unused");
      prompt_secret = (fun _ -> Error "unused");
      prompt_code = (fun _ -> Error "unused");
      prompt_field = (fun _ -> Error "unused");
      sleep_ms = (fun _ -> ());
      emit = (fun _ -> ());
    }
  in
  Connect_exec.create
    {
      Connect_exec.client;
      integrations = (fun () -> mock.integrations);
      open_url = (fun _ -> Ok ());
      copy = (fun _ -> true);
      rename_credential =
        (fun id label ->
          map_connections mock
            (List.map (function
              | Auth_models.Credential_connection cred when cred.id = id ->
                  Auth_models.Credential_connection { cred with label }
              | other -> other));
          Ok ());
      remove_credential =
        (fun id ->
          map_connections mock
            (List.filter (function
              | Auth_models.Credential_connection cred -> cred.id <> id
              | Auth_models.Env_connection _ -> true));
          Ok ());
      activate_credential = (fun _ -> Ok ());
      on_connected = None;
      now_ms = (fun () -> 1_000_000);
    }

(* provider.connect -> Anthropic row -> manage dialog over both
   members' accounts. *)
let open_manage integrations =
  let state =
    Tui_app.create ~width:80 ~height:40 ~integrations tui
  in
  let state, _ = Tui_app.dispatch_command state "provider.connect" in
  let state, _ = Tui_app.step_term_event state enter in
  (match state.Tui_app.connect_view with
   | Some (Tui_app.Connect_accounts { integration_id = "anthropic"; _ }) ->
       ()
   | _ -> failwith "par575: manage opens on anthropic");
  state

let accounts_parent state =
  match state.Tui_app.connect_view with
  | Some (Tui_app.Connect_accounts { integration_id; _ }) ->
      Some integration_id
  | _ -> None

(* Deleting the member's account while the parent still has one
   stays in the parent's manage dialog, with no toast. *)
let () =
  let integrations =
    [
      anthropic [ credential "cred-a" "Anthropic key" ];
      claude_agent [ credential "cred-c" "Claude login" ];
    ]
  in
  let mock = { integrations } in
  let executor = executor_of mock in
  let state = open_manage integrations in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_delete "cred-c")
  in
  check "member delete stays in parent manage"
    (accounts_parent state = Some "anthropic");
  check "member delete does not toast disconnected"
    (match state.Tui_app.toast with
     | Some message -> not (contains message "Disconnected")
     | None -> true);
  (* the last account across members closes with the parent name *)
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_delete "cred-a")
  in
  check "last delete closes" (state.Tui_app.connect_view = None);
  check "last delete toasts the parent"
    (match state.Tui_app.toast with
     | Some message -> contains message "Disconnected Anthropic"
     | None -> false)

(* Deleting the member's account when it is the only one across
   members still names the parent row, not the member. *)
let () =
  let integrations =
    [ anthropic []; claude_agent [ credential "cred-c" "Claude login" ] ]
  in
  let mock = { integrations } in
  let executor = executor_of mock in
  let state = open_manage integrations in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_delete "cred-c")
  in
  check "sole member delete closes" (state.Tui_app.connect_view = None);
  check "sole member delete toasts the parent"
    (match state.Tui_app.toast with
     | Some message -> contains message "Disconnected Anthropic"
     | None -> false)

(* Rename and activate of a member account reopen the parent's
   manage dialog (integration/mod.rs rename/manage, choose). *)
let () =
  let integrations =
    [
      anthropic [ credential "cred-a" "Anthropic key" ];
      claude_agent [ credential "cred-c" "Claude login" ];
    ]
  in
  let mock = { integrations } in
  let executor = executor_of mock in
  let state = open_manage integrations in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_rename ("cred-c", "Work login"))
  in
  check "member rename reopens parent manage"
    (accounts_parent state = Some "anthropic");
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_activate "cred-c")
  in
  check "member activate reopens parent manage"
    (accounts_parent state = Some "anthropic")

(* --- pins: palette settings rows only while filtering
       (ui/palette.rs palette + dialogs/settings.rs
       palette_options: search footer "Settings · <category>") --- *)

let () =
  let settings =
    [
      {
        Tui_dialog.setting_id = "session.sidebar";
        setting_title = "Sidebar";
        setting_category = "Session";
        setting_keywords = [ "side panel" ];
      };
    ]
  in
  let values dialog =
    List.map
      (fun (item : Tui_dialog.item) -> item.value)
      (Tui_dialog.visible_options dialog)
  in
  let unfiltered = Tui_dialog.command_palette ~settings () in
  check "setting row hidden unfiltered"
    (not (List.mem "setting:session.sidebar" (values unfiltered)));
  let filtered =
    Tui_dialog.command_palette ~settings ~filter:"side panel" ()
  in
  check "setting row found by keyword"
    (List.mem "setting:session.sidebar" (values filtered));
  let row =
    List.find
      (fun (item : Tui_dialog.item) ->
        item.value = "setting:session.sidebar")
      (Tui_dialog.visible_options filtered)
  in
  check "setting search footer"
    (row.search_footer = Some "Settings \xc2\xb7 Session")

(* --- pins: variant dialog (dialogs/variant.rs: Default first,
       a literal "default" variant not repeated, no filter) --- *)

let () =
  let dialog =
    Tui_dialogs.variant_dialog ~current:"high"
      [ "default"; "low"; "high" ]
  in
  check "variant rows"
    (List.map
       (fun (item : Tui_dialog.item) -> item.value)
       dialog.Tui_dialog.options
     = [ "default"; "low"; "high" ]);
  check "variant render_filter off" (not dialog.Tui_dialog.render_filter);
  check "variant default means none"
    (Tui_dialogs.variant_value "default" = None
    && Tui_dialogs.variant_value "high" = Some "high")

let () = print_endline "test_par575 ok"
