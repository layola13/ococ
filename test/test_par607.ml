(* par607: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell,integration/mod,integration/form}.rs,
   packages/tui/src/component/dialog-{model,model-free,
   integration,go-upsell}.tsx).

   Gap fixed: Go upsell "subscribe" opened the connect panel
   and stopped there -- go_attempt was never fed, so the panel
   sat on "Starting authorization..." forever, with no device
   sign-in, poll, cancel, or finish. The original
   (dialogs/go_upsell.rs Connect) starts the opencode
   integration's device OAuth with the method form's defaults
   as the answer, polls it every 500ms, cancels on close,
   toasts and closes on failure, and on completion syncs and
   finishes on the first allowed Go model (global-region
   models skipped), resending the restored prompt; an
   already-valid sign-in syncs and finishes without a new
   attempt, and no allowed Go model opens the model picker. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par607: " ^ name)

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"free-1" ~provider:"opencode" ~directory:"/tmp"
    ~color_enabled:false session

let credential ?status id label =
  Auth_models.Credential_connection
    { id; label; method_name = "oauth"; status; identity = None }

let model ?(deprecated = false) provider_id model_id : Tui_dialog.model_entry =
  {
    provider_id;
    provider_name = provider_id;
    model_id;
    name = model_id;
    favorite = false;
    free = false;
    detail_text = None;
    recent_rank = None;
    favorite_rank = None;
    family = None;
    variants = [];
    facts_text = "";
    deprecated;
  }

let go_models =
  [
    model "opencode" "free-1";
    model "opencode-go" "deepseek-v4-pro";
    model ~deprecated:true "opencode-go" "old-go";
    model "opencode-go" "glm-5";
  ]

let device_method =
  Auth_login.OAuth_method
    {
      id = "device";
      label = "OpenCode account";
      form =
        Some
          [
            Auth_login.form_field ~key:"org" ~default:(Json.String "acme")
              "string";
            Auth_login.form_field ~key:"link" ~default:(Json.Bool true)
              "external";
            Auth_login.form_field ~key:"note" "string";
          ];
    }

let opencode_integration connections =
  Connect.integration ~id:"opencode" ~name:"OpenCode"
    ~methods:[ device_method ] ~connections ()

(* --- pure helpers --- *)

let () =
  check "first allowed go model skips global-region and deprecated"
    (Connect.first_allowed_go_model
       [
         ("opencode-go", "deepseek-flash", false);
         ("opencode-go", "glm-5", true);
         ("other", "glm-5", false);
         ("opencode-go", "kimi", false);
       ]
     = Some ("opencode-go", "kimi"));
  check "no allowed go model"
    (Connect.first_allowed_go_model
       [ ("opencode-go", "deepseek-v4-flash", false) ]
     = None);
  check "valid reads the first credential"
    (Connect.go_connect_valid
       (opencode_integration
          [
            Auth_models.Env_connection
              { name = "OPENCODE_API_KEY"; status = None };
            credential "a" "A";
          ]));
  check "valid false on a statused first credential"
    (not
       (Connect.go_connect_valid
          (opencode_integration
             [
               credential
                 ~status:{ Auth_models.url = None; message = "needs_auth" }
                 "a" "A";
               credential "b" "B";
             ])));
  check "form answer keeps non-external defaults only"
    (match device_method with
     | Auth_login.OAuth_method { form = Some fields; _ } ->
         Connect.go_form_answer fields
         = Some [ ("org", Json.String "acme") ]
     | _ -> false);
  check "form answer none without defaults"
    (Connect.go_form_answer
       [ Auth_login.form_field ~key:"note" "string" ]
     = None)

(* --- executor over a mock --- *)

type mock = {
  mutable integrations : Connect.integration list;
  mutable oauth_calls : (string * (string * Json.t) list option) list;
  mutable cancelled : string list;
  mutable status : Auth_login.attempt_status;
}

let executor_of mock =
  let client : Auth_login.client =
    {
      load_integrations =
        (fun () -> Ok (List.map Connect.to_auth_login mock.integrations));
      wellknown_add = (fun _ -> Ok ());
      connect_key = (fun ~integration_id:_ ~key:_ ~answer:_ -> Ok ());
      connect_external =
        (fun ~integration_id:_ ~method_id:_ ~answer:_ -> Ok ());
      oauth_connect =
        (fun ~integration_id:_ ~method_id ~answer ~label:_ ->
          mock.oauth_calls <- mock.oauth_calls @ [ (method_id, answer) ];
          Ok
            {
              Auth_login.attempt_id = "con_go";
              url = "https://example.com/device";
              instructions = "Enter code ABCD-1234";
              mode = "auto";
              paste = false;
              notice = None;
              created_ms = 0;
              expires_ms = 2_000_000;
            });
      oauth_status =
        (fun ~integration_id:_ ~attempt_id:_ ->
          (match mock.status with
           | Auth_login.Complete ->
               mock.integrations <-
                 [ opencode_integration [ credential "me" "Me" ] ]
           | _ -> ());
          Ok mock.status);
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
      integrations = (fun () -> mock.integrations);
      open_url = (fun _ -> Ok ());
      copy = (fun _ -> true);
      rename_credential = (fun _ _ -> Ok ());
      remove_credential = (fun _ -> Ok ());
      activate_credential = (fun _ -> Ok ());
      on_connected = None;
      now_ms = (fun () -> 1_000_000);
    }

let fresh_mock integrations =
  { integrations; oauth_calls = []; cancelled = []; status = Auth_login.Pending }

let go_state mock =
  let state =
    Tui_app.create ~width:80 ~height:40 ~models:go_models
      ~integrations:mock.integrations tui
  in
  let state =
    {
      state with
      Tui_app.input =
        { state.Tui_app.input with text = "hello go"; cursor = 8 };
    }
  in
  Tui_app.open_go_upsell_connect state

(* subscribe starts the device attempt; poll completes it *)
let () =
  let mock = fresh_mock [ opencode_integration [] ] in
  let executor = executor_of mock in
  let state =
    Connect_exec.handle executor (go_state mock)
      (Tui_app.Go_upsell_action "subscribe")
  in
  check "device oauth started with form defaults"
    (mock.oauth_calls
     = [ ("device", Some [ ("org", Json.String "acme") ]) ]);
  check "attempt fed to the panel"
    (match state.Tui_app.go_attempt with
     | Some attempt -> attempt.Tui_screens.go_url = "https://example.com/device"
     | None -> false);
  check "title is the method label"
    (state.Tui_app.go_connect_title = "OpenCode account");
  let state, active = Connect_exec.poll executor state in
  check "pending poll keeps waking" active;
  mock.status <- Auth_login.Complete;
  let state, active = Connect_exec.poll executor state in
  check "complete poll settles" (not active);
  check "connected toast" (state.Tui_app.toast = Some "Connected OpenCode");
  check "first allowed go model selected"
    ((Tui_app.tui state).Tui.provider = "opencode-go"
    && (Tui_app.tui state).Tui.model = "glm-5");
  check "restored prompt queued to resend"
    (state.Tui_app.go_resend = Some ("opencode-go/glm-5", "hello go"));
  check "panel closed" (state.Tui_app.panel = None)

(* already valid: sync and finish, no attempt, no toast *)
let () =
  let mock = fresh_mock [ opencode_integration [ credential "me" "Me" ] ] in
  let executor = executor_of mock in
  let state =
    Connect_exec.handle executor (go_state mock)
      (Tui_app.Go_upsell_action "subscribe")
  in
  check "no oauth for a valid sign-in" (mock.oauth_calls = []);
  check "no toast for a valid sign-in" (state.Tui_app.toast = None);
  check "go model selected"
    ((Tui_app.tui state).Tui.model = "glm-5")

(* no allowed go model: the model picker opens *)
let () =
  let mock = fresh_mock [ opencode_integration [ credential "me" "Me" ] ] in
  let executor = executor_of mock in
  let state =
    Tui_app.create ~width:80 ~height:40
      ~models:[ model "opencode" "free-1" ]
      ~integrations:mock.integrations tui
  in
  let state = Tui_app.open_go_upsell_connect state in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Go_upsell_action "subscribe")
  in
  check "model picker opens without a go model"
    (match state.Tui_app.dialog with
     | Some (Tui_app.Models, _) -> true
     | _ -> false)

(* closing cancels; failure toasts and closes *)
let () =
  let mock = fresh_mock [ opencode_integration [] ] in
  let executor = executor_of mock in
  let state =
    Connect_exec.handle executor (go_state mock)
      (Tui_app.Go_upsell_action "subscribe")
  in
  let _state =
    Connect_exec.handle executor state Tui_app.Go_connect_cancel
  in
  check "close cancels the attempt" (mock.cancelled = [ "con_go" ]);
  let mock = fresh_mock [ opencode_integration [] ] in
  mock.status <- Auth_login.Failed "denied";
  let executor = executor_of mock in
  let state =
    Connect_exec.handle executor (go_state mock)
      (Tui_app.Go_upsell_action "subscribe")
  in
  let state, active = Connect_exec.poll executor state in
  check "failed poll settles" (not active);
  check "failure toasts" (state.Tui_app.toast = Some "denied");
  check "failure closes the panel" (state.Tui_app.panel = None)

(* the device method lands late: the poll retries the start *)
let () =
  let mock = fresh_mock [] in
  let executor = executor_of mock in
  let state =
    Connect_exec.handle executor (go_state mock)
      (Tui_app.Go_upsell_action "subscribe")
  in
  check "waiting without the integration" (mock.oauth_calls = []);
  mock.integrations <- [ opencode_integration [] ];
  let state, active = Connect_exec.poll executor state in
  check "late start polls" active;
  check "late start began the attempt" (List.length mock.oauth_calls = 1);
  check "late attempt fed"
    (state.Tui_app.go_attempt <> None)

let () = print_endline "test_par607 ok"
