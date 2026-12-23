(* par587: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/tui/src/component/dialog-integration.tsx,
   packages/cli-rs/crates/tui/src/dialogs/integration/mod.rs,
   dialogs/{model,free_models,variant}.rs).

   Gap fixed: the connected toast's baseline moved with the
   catalog. connected() in the original reads the integration
   captured when its method was picked (open_method's
   IntegrationInfo): the toast name is that integration's name
   and "who signed in" is the first credential not among the
   ones it already had then. The replica re-read the catalog
   when the attempt started (after the form) and again when a
   key was submitted, and took the name from the refreshed
   list, so a credential another client added while the form
   or key prompt was open was absorbed into the baseline (the
   toast named the new key instead of that credential) and a
   rename in between renamed the toast. The method pick now
   captures a Connect.snapshot on the state, carried through
   the form and the key prompt; the executor settles against
   it, falling back to the current catalog only without one. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par587: " ^ name)

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"m" ~provider:"p" ~directory:"/tmp"
    ~color_enabled:false session

let credential id label =
  Auth_models.Credential_connection
    { id; label; method_name = "key"; status = None; identity = None }

let integration ~id ~name ~methods connections =
  Connect.integration ~id ~name ~methods ~connections ()

(* --- snapshot: credential ids only, env connections excluded --- *)

let () =
  let item =
    integration ~id:"acme" ~name:"Acme" ~methods:[]
      [
        Auth_models.Env_connection
          { name = "ACME_KEY"; status = None };
        credential "old" "Old";
      ]
  in
  let snapshot = Connect.snapshot_of item in
  check "snapshot id/name"
    (snapshot.Connect.snapshot_id = "acme"
    && snapshot.Connect.snapshot_name = "Acme");
  check "snapshot before ids are credentials only"
    (snapshot.Connect.snapshot_before_ids = [ "old" ])

(* --- executor over a mutating mock --- *)

type mock = { mutable integrations : Connect.integration list }

let append_credential mock id label =
  mock.integrations <-
    List.map
      (fun (item : Connect.integration) ->
        { item with connections = item.connections @ [ credential id label ] })
      mock.integrations

let executor_of mock =
  let client : Auth_login.client =
    {
      load_integrations =
        (fun () -> Ok (List.map Connect.to_auth_login mock.integrations));
      wellknown_add = (fun _ -> Ok ());
      connect_key =
        (fun ~integration_id:_ ~key:_ ~answer:_ ->
          append_credential mock "mine" "Mine";
          Ok ());
      connect_external = (fun ~integration_id:_ ~method_id:_ ~answer:_ -> Ok ());
      oauth_connect =
        (fun ~integration_id:_ ~method_id:_ ~answer:_ ~label:_ ->
          Ok
            {
              Auth_login.attempt_id = "con_1";
              url = "https://example.com/auth";
              instructions = "Sign in";
              mode = "auto";
              paste = false;
              notice = None;
              created_ms = 0;
              expires_ms = 2_000_000;
            });
      oauth_status =
        (fun ~integration_id:_ ~attempt_id:_ ->
          append_credential mock "mine" "Mine";
          Ok Auth_login.Complete);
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
      remove_credential = (fun _ -> Ok ());
      activate_credential = (fun _ -> Ok ());
      on_connected = None;
      now_ms = (fun () -> 1_000_000);
    }

let anthropic ~name connections =
  integration ~id:"anthropic" ~name
    ~methods:[ Auth_login.Key_method { label = Some "API key"; form = None } ]
    connections

(* --- key prompt: baseline stands from the method pick --- *)

let () =
  let picked = anthropic ~name:"Anthropic" [ credential "old" "Old" ] in
  let mock = { integrations = [ picked ] } in
  let executor = executor_of mock in
  let state =
    Tui_app.create ~width:80 ~height:40 ~integrations:[ picked ] tui
  in
  let choice : Connect.choice =
    {
      integration = picked;
      method_ = Auth_login.Key_method { label = Some "API key"; form = None };
    }
  in
  let state, _ = Tui_app.open_connect_method state choice in
  check "key prompt opens"
    (match state.Tui_app.connect_view with
     | Some (Tui_app.Connect_key _) -> true
     | _ -> false);
  (* another client adds a credential and the catalog renames
     the integration while the prompt is open *)
  mock.integrations <-
    [
      anthropic ~name:"Anthropic Renamed"
        [ credential "old" "Old"; credential "other" "Other" ];
    ];
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_key_submit ("anthropic", "secret"))
  in
  check "toast names the picked integration and the first new credential"
    (state.Tui_app.toast = Some "Connected Anthropic as Other")

(* --- form + oauth: baseline stands from before the form --- *)

let () =
  let field =
    Auth_login.form_field ~required:true ~title:"Deployment"
      ~key:"deployment" "string"
  in
  let method_ =
    Auth_login.OAuth_method
      { id = "browser"; label = "Sign in"; form = Some [ field ] }
  in
  let picked =
    integration ~id:"acme" ~name:"Acme" ~methods:[ method_ ]
      [ credential "old" "Old" ]
  in
  let mock = { integrations = [ picked ] } in
  let executor = executor_of mock in
  let state =
    Tui_app.create ~width:80 ~height:40 ~integrations:[ picked ] tui
  in
  let choice : Connect.choice = { integration = picked; method_ } in
  let state, _ = Tui_app.open_connect_method state choice in
  let form =
    match state.Tui_app.connect_view with
    | Some (Tui_app.Connect_form form) -> form
    | _ -> failwith "par587: expected connect form"
  in
  (* the catalog moves while the form is being answered *)
  mock.integrations <-
    [
      integration ~id:"acme" ~name:"Acme Renamed" ~methods:[ method_ ]
        [ credential "old" "Old"; credential "other" "Other" ];
    ];
  let state = Tui_app.set_integrations state mock.integrations in
  let state, _ =
    Tui_app.step_connect_form state form (Tui_dialog.Char "x")
  in
  let form =
    match state.Tui_app.connect_view with
    | Some (Tui_app.Connect_form form) -> form
    | _ -> failwith "par587: expected connect form after typing"
  in
  let state, action =
    Tui_app.step_connect_form state form Tui_dialog.Enter
  in
  let state = Connect_exec.handle executor state action in
  let state, polling = Connect_exec.poll executor state in
  check "oauth poll settles" (not polling);
  check "form toast keeps the picked baseline"
    (state.Tui_app.toast = Some "Connected Acme as Other")

(* --- pins: no captured snapshot, the current catalog is the
       baseline; a closed connect drops its snapshot --- *)

let () =
  let current =
    anthropic ~name:"Anthropic"
      [ credential "old" "Old"; credential "other" "Other" ]
  in
  let mock = { integrations = [ current ] } in
  let executor = executor_of mock in
  let state =
    Tui_app.create ~width:80 ~height:40 ~integrations:[ current ] tui
  in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_key_submit ("anthropic", "secret"))
  in
  check "without a snapshot the submit-time catalog is the baseline"
    (state.Tui_app.toast = Some "Connected Anthropic as Mine");
  (* open, close, then submit: the stale snapshot must not
     resurrect the pick-time baseline *)
  let picked = anthropic ~name:"Anthropic" [ credential "old" "Old" ] in
  let mock = { integrations = [ current ] } in
  let executor = executor_of mock in
  let state =
    Tui_app.create ~width:80 ~height:40 ~integrations:[ picked ] tui
  in
  let choice : Connect.choice =
    {
      integration = picked;
      method_ = Auth_login.Key_method { label = Some "API key"; form = None };
    }
  in
  let state, _ = Tui_app.open_connect_method state choice in
  let state = Tui_app.close_connect state in
  let state =
    Connect_exec.handle executor state
      (Tui_app.Connect_key_submit ("anthropic", "secret"))
  in
  check "closing the connect drops the snapshot"
    (state.Tui_app.toast = Some "Connected Anthropic as Mine")

let () = print_endline "test_par587 ok"
