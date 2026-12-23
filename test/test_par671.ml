(* par671: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/integration/mod.rs
   Manage::remove, packages/tui/src/component/
   dialog-integration.tsx manageConnections delete action).

   Gap fixed: deleting an account whose row is already gone from
   the catalog (another client removed it, or the catalog
   refreshed empty while the manage dialog stood open) closed
   the dialog with a "Disconnected <name>" toast. Both
   frontends compute the final-account flag as an equality --
   cli-rs `let last = list.len() == 1` over all_credentials of
   the current members, TS `const final = credentials().length
   === 1` -- and only then toast and clear the dialog; with
   zero accounts left the remove settles quietly and the manage
   dialog stays. The replica executor used `count <= 1`, so the
   zero case (including the parent integration itself having
   left the catalog, which toasted "Disconnected " with an
   empty name) took the final-account path. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par671: " ^ name)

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

let credential ?identity id label =
  Auth_models.Credential_connection
    { id; label; method_name = "oauth"; status = None; identity }

let env_connection name =
  Auth_models.Env_connection { name; status = None }

let key label = Auth_login.Key_method { label; form = None }

let anthropic connections =
  Connect.integration ~id:"anthropic" ~name:"Anthropic"
    ~methods:[ key (Some "API key") ] ~connections ()

let claude_agent connections =
  Connect.integration ~id:"claude-agent" ~name:"Claude Agent"
    ~methods:
      [ Auth_login.OAuth_method { id = "browser"; label = "Browser"; form = None } ]
    ~connections ()

(* --- executor over a mutating mock (par575 harness shape) --- *)

type mock = {
  mutable integrations : Connect.integration list;
  mutable remove_result : (unit, string) result;
}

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
      rename_credential = (fun _ _ -> Ok ());
      remove_credential =
        (fun id ->
          (match mock.remove_result with
           | Ok () ->
               map_connections mock
                 (List.filter (function
                   | Auth_models.Credential_connection cred -> cred.id <> id
                   | Auth_models.Env_connection _ -> true))
           | Error _ -> ());
          mock.remove_result);
      activate_credential = (fun _ -> Ok ());
      on_connected = None;
      now_ms = (fun () -> 1_000_000);
    }

(* The manage dialog opens over the state snapshot; the executor
   reads its own catalog, which a test may already have emptied. *)
let open_manage integrations =
  let state = Tui_app.create ~width:80 ~height:40 ~integrations tui in
  let state, _ = Tui_app.dispatch_command state "provider.connect" in
  let state, _ = Tui_app.step_term_event state enter in
  (match state.Tui_app.connect_view with
   | Some (Tui_app.Connect_accounts { integration_id = "anthropic"; _ }) ->
       ()
   | _ -> failwith "par671: manage opens on anthropic");
  state

let accounts_parent state =
  match state.Tui_app.connect_view with
  | Some (Tui_app.Connect_accounts { integration_id; _ }) ->
      Some integration_id
  | _ -> None

let toast_contains state needle =
  match state.Tui_app.toast with
  | Some message -> contains message needle
  | None -> false

let shown =
  [ anthropic [ credential "cred-a" "Anthropic key" ]; claude_agent [] ]

(* --- the gap: zero accounts left is not the final account --- *)

let () =
  let mock =
    { integrations = [ anthropic []; claude_agent [] ]; remove_result = Ok () }
  in
  let executor = executor_of mock in
  let state = open_manage shown in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_delete "cred-a")
  in
  check "already-gone delete stays in manage"
    (accounts_parent state = Some "anthropic");
  check "already-gone delete does not toast disconnected"
    (not (toast_contains state "Disconnected"))

(* The parent integration itself left the catalog: still no
   final-account toast (it read "Disconnected " before), and the
   dialog is not cleared. *)
let () =
  let mock = { integrations = []; remove_result = Ok () } in
  let executor = executor_of mock in
  let state = open_manage shown in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_delete "cred-a")
  in
  check "parent-gone delete does not toast disconnected"
    (not (toast_contains state "Disconnected"));
  check "parent-gone delete keeps the dialog"
    (accounts_parent state = Some "anthropic")

(* --- pins: exactly one account is final, more is not --- *)

let () =
  let mock = { integrations = shown; remove_result = Ok () } in
  let executor = executor_of mock in
  let state = open_manage shown in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_delete "cred-a")
  in
  check "final delete closes" (state.Tui_app.connect_view = None);
  check "final delete toasts disconnected"
    (toast_contains state "Disconnected Anthropic")

(* An env connection is not an account: one credential beside it
   is still the final account (all_credentials). *)
let () =
  let integrations =
    [
      anthropic
        [ credential "cred-a" "Anthropic key"; env_connection "ANTHROPIC_KEY" ];
      claude_agent [];
    ]
  in
  let mock = { integrations; remove_result = Ok () } in
  let executor = executor_of mock in
  let state = open_manage integrations in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_delete "cred-a")
  in
  check "env beside final credential still closes"
    (state.Tui_app.connect_view = None);
  check "env beside final credential toasts"
    (toast_contains state "Disconnected Anthropic")

(* Duplicate rows carrying one credential id count as two
   accounts, so the delete is not final. *)
let () =
  let integrations =
    [
      anthropic
        [ credential "cred-a" "Anthropic key"; credential "cred-a" "Copy" ];
      claude_agent [];
    ]
  in
  let mock = { integrations; remove_result = Ok () } in
  let executor = executor_of mock in
  let state = open_manage integrations in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_delete "cred-a")
  in
  check "duplicate rows are not final"
    (accounts_parent state = Some "anthropic");
  check "duplicate rows do not toast disconnected"
    (not (toast_contains state "Disconnected"))

(* A sole identity account signs out everywhere (remove()'s
   identity wording, empty identity included by is_some). *)
let () =
  let integrations =
    [
      anthropic
        [ credential ~identity:"alice@example.com" "cred-a" "Anthropic key" ];
      claude_agent [];
    ]
  in
  let mock = { integrations; remove_result = Ok () } in
  let executor = executor_of mock in
  let state = open_manage integrations in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_delete "cred-a")
  in
  check "identity final delete closes" (state.Tui_app.connect_view = None);
  check "identity final delete toasts signed out"
    (toast_contains state "Signed out of alice@example.com everywhere")

(* A failed remove toasts the error and stays, final or not. *)
let () =
  let mock =
    { integrations = shown; remove_result = Error "remove failed" }
  in
  let executor = executor_of mock in
  let state = open_manage shown in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_account_delete "cred-a")
  in
  check "failed delete stays in manage"
    (accounts_parent state = Some "anthropic");
  check "failed delete toasts the error"
    (toast_contains state "remove failed")

let () = print_endline "test_par671 ok"
