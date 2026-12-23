(* par571: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,agent,mcp,skill,usage,usage_model}.rs,
   dialogs/integration/{mod,form}.rs, local.rs;
   packages/tui/src/component/{dialog-model,dialog-model-free,
   dialog-integration,dialog-mcp}.tsx, util/{model,
   connected-provider}.ts).

   Gap fixed: the connect method picker lost which row was
   picked when two choices shared a method value. The original
   carries the choice itself (cli-rs select_method rows hold
   the row index; TS selectMethod onSelect closes over the
   choice), so a key method beside an OAuth method whose id is
   "key", two key methods with different labels/forms, or a
   command and an OAuth method with one id each open the row
   picked. The replica addressed rows by
   "<integration>\n<method value>" and re-found the first match
   in the picker handler, in the form finish, and again in the
   executor, so the later row opened (and started) the earlier
   method. Repeated values now carry their occurrence; the
   first occurrence keeps the plain spelling, and the executor
   strips the suffix back to the wire method id. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par571: " ^ name)

let session = Session.create_new ~title:"t" ()

let tui =
  Tui.create ~model:"m" ~provider:"p" ~directory:"/tmp"
    ~color_enabled:false session

let enter = `Key (`ASCII 'M', [ `Ctrl ])
let down = `Key (`Arrow `Down, [])

let state_of integrations =
  Tui_app.create ~width:80 ~height:40 ~integrations tui

(* provider.connect -> first integration row -> method picker,
   then [steps] down and Enter on the method row. *)
let pick_method integrations steps =
  let state = state_of integrations in
  let state, _ = Tui_app.dispatch_command state "provider.connect" in
  let state, _ = Tui_app.step_term_event state enter in
  let rec go state = function
    | 0 -> state
    | n ->
        let state, _ = Tui_app.step_term_event state down in
        go state (n - 1)
  in
  Tui_app.step_term_event (go state steps) enter

let oauth id label =
  Auth_login.OAuth_method { id; label; form = None }

let key ?form label = Auth_login.Key_method { label; form }

(* --- dialog values distinguish repeated method values --- *)

let () =
  let acme =
    Connect.integration ~id:"acme" ~name:"Acme"
      ~methods:[ oauth "key" "Browser"; key (Some "Work key") ]
      ~connections:[] ()
  in
  let choices = Connect.choices [ acme ] in
  let dialog = Connect.method_dialog ~new_designs:true acme choices in
  let values =
    List.map
      (fun (item : Tui_dialog.item) -> item.value)
      dialog.Tui_dialog.options
  in
  check "repeated method values distinct"
    (values = [ "acme\nkey"; "acme\nkey\n1" ]);
  check "second row resolves to the key method"
    (match Connect.choice_of_method_dialog_value choices "acme\nkey\n1" with
     | Some choice -> (
         match choice.method_ with
         | Auth_login.Key_method { label = Some "Work key"; _ } -> true
         | _ -> false)
     | None -> false);
  check "first row resolves to the oauth method"
    (match Connect.choice_of_method_dialog_value choices "acme\nkey" with
     | Some choice -> (
         match choice.method_ with
         | Auth_login.OAuth_method { id = "key"; _ } -> true
         | _ -> false)
     | None -> false)

(* --- picking the key row opens the key prompt, not OAuth --- *)

let () =
  let acme =
    Connect.integration ~id:"acme" ~name:"Acme"
      ~methods:[ oauth "key" "Browser"; key (Some "Work key") ]
      ~connections:[] ()
  in
  let state, action = pick_method [ acme ] 1 in
  check "key row action is not the oauth start"
    (action = Tui_app.Continue);
  check "key row opens its own prompt"
    (match state.Tui_app.connect_view with
     | Some (Tui_app.Connect_key prompt) -> prompt.cp_title = "Work key"
     | _ -> false)

(* --- two key methods keep their labels --- *)

let () =
  let acme =
    Connect.integration ~id:"acme" ~name:"Acme"
      ~methods:
        [
          oauth "browser" "Browser";
          key (Some "First key");
          key (Some "Second key");
        ]
      ~connections:[] ()
  in
  let state, _ = pick_method [ acme ] 2 in
  check "second key row opens the second prompt"
    (match state.Tui_app.connect_view with
     | Some (Tui_app.Connect_key prompt) -> prompt.cp_title = "Second key"
     | _ -> false)

(* --- executor mock: which client call a picked row starts --- *)

type mock = {
  mutable integrations : Connect.integration list;
  mutable oauth_calls : (string * string) list;
  mutable command_calls : (string * string) list;
  mutable key_calls : (string * string * Auth_login.answer option) list;
}

let executor_of mock =
  let client : Auth_login.client =
    {
      load_integrations =
        (fun () -> Ok (List.map Connect.to_auth_login mock.integrations));
      wellknown_add = (fun _ -> Ok ());
      connect_key =
        (fun ~integration_id ~key ~answer ->
          mock.key_calls <- (integration_id, key, answer) :: mock.key_calls;
          Ok ());
      connect_external = (fun ~integration_id:_ ~method_id:_ ~answer:_ -> Ok ());
      oauth_connect =
        (fun ~integration_id ~method_id ~answer:_ ~label:_ ->
          mock.oauth_calls <- (integration_id, method_id) :: mock.oauth_calls;
          Ok
            {
              Auth_login.attempt_id = "con_1";
              url = "https://example.com/auth";
              instructions = "";
              mode = "auto";
              paste = false;
              notice = None;
              created_ms = 0;
              expires_ms = 2_000_000;
            });
      oauth_status = (fun ~integration_id:_ ~attempt_id:_ -> Ok Auth_login.Pending);
      oauth_complete = (fun ~integration_id:_ ~attempt_id:_ ~code:_ -> Ok ());
      oauth_cancel = (fun ~integration_id:_ ~attempt_id:_ -> ());
      command_connect =
        (fun ~integration_id ~method_id ->
          mock.command_calls <-
            (integration_id, method_id) :: mock.command_calls;
          Ok
            {
              Auth_login.command_attempt_id = "con_cmd";
              command_created_ms = 0;
              command_expires_ms = 2_000_000;
            });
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

let mock_of integrations =
  { integrations; oauth_calls = []; command_calls = []; key_calls = [] }

(* A command and an OAuth method with one id: the OAuth row
   starts OAuth, with the plain wire id. *)
let () =
  let acme =
    Connect.integration ~id:"acme" ~name:"Acme"
      ~methods:
        [
          Auth_login.Command_method
            { id = "run"; label = "Run command"; command = [ "true" ] };
          oauth "run" "Browser";
        ]
      ~connections:[] ()
  in
  let mock = mock_of [ acme ] in
  let executor = executor_of mock in
  let state, action = pick_method [ acme ] 1 in
  check "oauth row action carries its occurrence"
    (action = Tui_app.Connect_method_selected ("acme", "run\n1"));
  let _state = Connect_exec.handle executor state action in
  check "oauth row starts oauth with the wire id"
    (mock.oauth_calls = [ ("acme", "run") ] && mock.command_calls = [])

(* A key method with a form beside an OAuth method id "key"
   across the listed-under members: answering the form stashes
   the answers for the key submit instead of starting OAuth. *)
let () =
  let sure =
    Auth_login.form_field ~required:true ~title:"Sure" ~key:"sure"
      "boolean"
  in
  let anthropic =
    Connect.integration ~id:"anthropic" ~name:"Anthropic"
      ~methods:[ key ~form:[ sure ] (Some "Work key") ]
      ~connections:[] ()
  in
  let claude_agent =
    Connect.integration ~id:"claude-agent" ~name:"Claude Agent"
      ~methods:[ oauth "key" "Browser" ] ~connections:[] ()
  in
  let integrations = [ anthropic; claude_agent ] in
  let mock = mock_of integrations in
  let executor = executor_of mock in
  (* choices sort the OAuth method first, the key method second *)
  let state, action = pick_method integrations 1 in
  check "key form opens before any start" (action = Tui_app.Continue);
  check "key form is showing"
    (match state.Tui_app.connect_view with
     | Some (Tui_app.Connect_form _) -> true
     | _ -> false);
  let state, action = Tui_app.step_term_event state enter in
  check "form answer carries the key occurrence"
    (action
    = Tui_app.Connect_form_answer
        ("anthropic", "key\n1", [ ("sure", Json.Bool true) ]));
  check "form finish opens the key prompt"
    (match state.Tui_app.connect_view with
     | Some (Tui_app.Connect_key prompt) -> prompt.cp_title = "Work key"
     | _ -> false);
  let state = Connect_exec.handle executor state action in
  check "form answer does not start oauth" (mock.oauth_calls = []);
  let _state =
    Connect_exec.handle executor state
      (Tui_app.Connect_key_submit ("anthropic", "secret"))
  in
  check "key submit carries the form answers"
    (mock.key_calls
    = [ ("anthropic", "secret", Some [ ("sure", Json.Bool true) ]) ])

let () = print_endline "test_par571 ok"
