(* par631: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/{select,form,confirm,alert}.rs;
   packages/tui/src/component/dialog-{model,model-free,variant,
   integration,go-upsell}.tsx).

   Gap fixed: the Go connect poll kept polling through an
   integration-not-found status error until the attempt
   expired. That retry is dialogs/integration's unloaded()
   rule for a general OAuth/command attempt, whose integration
   may be missing while plugins reload; the Go connect
   (dialogs/go_upsell.rs Connect::poll, dialog-go-upsell.tsx
   poll) has no such arm -- every status error settles the
   attempt, toasts the message, and closes the panel, with no
   cancel (settled is set before fail, so close() does not
   cancel). The replica borrowed the integration retry, so a
   not-found error sat on "Waiting for authorization..."
   instead of failing.

   Probes pin the neighbouring Go poll edges: a generic status
   error and an expired status likewise toast and close
   without cancelling, and a failed start toasts and closes
   without an attempt to cancel. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par631: " ^ name)

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"free-1" ~provider:"opencode" ~directory:"/tmp"
    ~color_enabled:false session

let device_method =
  Auth_login.OAuth_method
    { id = "device"; label = "OpenCode account"; form = Some [] }

let opencode_integration =
  Connect.integration ~id:"opencode" ~name:"OpenCode"
    ~methods:[ device_method ] ~connections:[] ()

type mock = {
  mutable start_error : string option;
  mutable status : (Auth_login.attempt_status, string) result;
  mutable cancelled : string list;
  mutable status_calls : int;
}

let executor_of mock =
  let client : Auth_login.client =
    {
      load_integrations =
        (fun () -> Ok [ Connect.to_auth_login opencode_integration ]);
      wellknown_add = (fun _ -> Ok ());
      connect_key = (fun ~integration_id:_ ~key:_ ~answer:_ -> Ok ());
      connect_external =
        (fun ~integration_id:_ ~method_id:_ ~answer:_ -> Ok ());
      oauth_connect =
        (fun ~integration_id:_ ~method_id:_ ~answer:_ ~label:_ ->
          match mock.start_error with
          | Some message -> Error message
          | None ->
              Ok
                {
                  Auth_login.attempt_id = "con_go";
                  url = "https://example.com/device";
                  instructions = "Enter code ABCD-1234";
                  mode = "auto";
                  paste = false;
                  notice = None;
                  created_ms = 0;
                  (* far past now_ms below: the attempt is unexpired *)
                  expires_ms = 2_000_000;
                });
      oauth_status =
        (fun ~integration_id:_ ~attempt_id:_ ->
          mock.status_calls <- mock.status_calls + 1;
          mock.status);
      oauth_complete = (fun ~integration_id:_ ~attempt_id:_ ~code:_ -> Ok ());
      oauth_cancel =
        (fun ~integration_id:_ ~attempt_id ->
          mock.cancelled <- mock.cancelled @ [ attempt_id ]);
      command_connect = (fun ~integration_id:_ ~method_id:_ -> Error "unused");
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
      integrations = (fun () -> [ opencode_integration ]);
      open_url = (fun _ -> Ok ());
      copy = (fun _ -> true);
      rename_credential = (fun _ _ -> Ok ());
      remove_credential = (fun _ -> Ok ());
      activate_credential = (fun _ -> Ok ());
      on_connected = None;
      now_ms = (fun () -> 1_000_000);
    }

let fresh_mock () =
  {
    start_error = None;
    status = Ok Auth_login.Pending;
    cancelled = [];
    status_calls = 0;
  }

let subscribed mock =
  let executor = executor_of mock in
  let state =
    Tui_app.create ~width:80 ~height:40 ~models:[]
      ~integrations:[ opencode_integration ] tui
  in
  let state = Tui_app.open_go_upsell_connect state in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Go_upsell_action "subscribe")
  in
  (executor, state)

(* a not-found status error settles at once, unexpired or not *)
let () =
  let mock = fresh_mock () in
  mock.status <- Error "IntegrationNotFoundError: opencode";
  let executor, state = subscribed mock in
  let state, active = Connect_exec.poll executor state in
  check "not-found poll settles" (not active);
  check "not-found toasts the error"
    (state.Tui_app.toast = Some "IntegrationNotFoundError: opencode");
  check "not-found closes the panel" (state.Tui_app.panel = None);
  check "not-found does not cancel" (mock.cancelled = []);
  let _state, active = Connect_exec.poll executor state in
  check "no further poll after settling"
    (not active && mock.status_calls = 1)

(* a generic status error settles the same way *)
let () =
  let mock = fresh_mock () in
  mock.status <- Error "network down";
  let executor, state = subscribed mock in
  let state, active = Connect_exec.poll executor state in
  check "generic error poll settles" (not active);
  check "generic error toasts" (state.Tui_app.toast = Some "network down");
  check "generic error closes the panel" (state.Tui_app.panel = None);
  check "generic error does not cancel" (mock.cancelled = [])

(* an expired status toasts Authorization expired, no cancel *)
let () =
  let mock = fresh_mock () in
  mock.status <- Ok Auth_login.Expired;
  let executor, state = subscribed mock in
  let state, active = Connect_exec.poll executor state in
  check "expired poll settles" (not active);
  check "expired toasts"
    (state.Tui_app.toast = Some Connect.authorization_expired);
  check "expired closes the panel" (state.Tui_app.panel = None);
  check "expired does not cancel" (mock.cancelled = [])

(* a failed start toasts and closes, nothing to cancel *)
let () =
  let mock = fresh_mock () in
  mock.start_error <- Some "device flow unavailable";
  let executor, state = subscribed mock in
  check "failed start toasts"
    (state.Tui_app.toast = Some "device flow unavailable");
  check "failed start closes the panel" (state.Tui_app.panel = None);
  check "failed start does not cancel" (mock.cancelled = []);
  let _state, active = Connect_exec.poll executor state in
  check "failed start leaves no poll" (not active && mock.status_calls = 0)

let () = print_endline "test_par631 ok"
