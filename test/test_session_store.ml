open Ocaml_opencode_lib

let get_ok = function Ok value -> value | Error _ -> assert false

let field name = function
  | Message.Object fields -> List.assoc_opt name fields
  | _ -> None

let () =
  (* --- message JSON --- *)
  let model = Message.parse_model_ref "anthropic/claude-sonnet-4#high" in
  let user =
    Message.user ~metadata:[ ("source", Message.String "test") ] "hello\n\"lion\""
  in
  let user_json = Message_json.to_json user in
  assert (field "type" user_json = Some (Message.String "user"));
  assert (field "text" user_json = Some (Message.String "hello\n\"lion\""));
  assert (field "files" user_json = None);
  (match field "time" user_json with
   | Some (Message.Object [ ("created", Message.Int _) ]) -> ()
   | _ -> assert false);
  assert (get_ok (Message_json.of_json user_json) = user);
  assert (get_ok (Message_json.of_string (Message_json.to_string user)) = user);
  (* Assistant with reasoning, text and a completed tool *)
  let tool =
    Message.Tool
      {
        id = "call_1";
        name = "read";
        executed = Some true;
        native = None;
        state =
          Message.Completed
            {
              input = [ ("path", Message.String "README.md") ];
              content =
                [
                  Message.ToolText { text = "contents" };
                  Message.ToolFile
                    { uri = "file:///tmp/a.png"; mime = "image/png"; name = None };
                ];
              metadata = Some [ ("truncated", Message.Bool false) ];
            };
        time_created = 1000L;
        time_ran = Some 1001L;
        time_completed = Some 1002L;
      }
  in
  let assistant =
    Message.assistant ~agent:"build" ~model ~finish:"stop" ~cost:0.25
      ~tokens:
        {
          Message.input = 10.;
          output = 20.;
          reasoning = 5.;
          cache_read = 3.;
          cache_write = 1.;
        }
      [
        Message.Reasoning
          {
            text = "thinking";
            native = None;
            time_created = Some 900L;
            time_completed = Some 950L;
          };
        Message.Text { text = "answer"; native = None };
        tool;
      ]
  in
  let assistant_json = Message_json.to_json assistant in
  assert (field "type" assistant_json = Some (Message.String "assistant"));
  (match field "model" assistant_json with
   | Some model_json ->
       assert (field "providerID" model_json = Some (Message.String "anthropic"));
       assert (field "id" model_json = Some (Message.String "claude-sonnet-4"));
       assert (field "variant" model_json = Some (Message.String "high"))
   | None -> assert false);
  (match field "tokens" assistant_json with
   | Some tokens -> (
       match field "cache" tokens with
       | Some cache ->
           assert (field "read" cache = Some (Message.Float 3.));
           assert (field "write" cache = Some (Message.Float 1.))
       | None -> assert false)
   | None -> assert false);
  assert (field "credentialID" assistant_json = None);
  assert (get_ok (Message_json.of_json assistant_json) = assistant);
  assert (
    get_ok (Message_json.of_string (Message_json.to_string assistant))
    = assistant);
  (* Tool states and other variants round-trip *)
  let streaming =
    Message.assistant ~agent:"build" ~model
      [
        Message.Tool
          {
            id = "call_2";
            name = "bash";
            executed = None;
            native = None;
            state = Message.Streaming { input = "{\"command\"" };
            time_created = 2000L;
            time_ran = None;
            time_completed = None;
          };
      ]
  in
  assert (get_ok (Message_json.of_json (Message_json.to_json streaming)) = streaming);
  let errored =
    Message.assistant ~agent:"build" ~model
      ~error:
        {
          Message.type_ = "provider";
          message = "rate limited";
          status = Some 429;
          retryAfterMs = Some 5000;
          response_body = None;
        }
      []
  in
  assert (get_ok (Message_json.of_json (Message_json.to_json errored)) = errored);
  List.iter
    (fun message ->
      assert (get_ok (Message_json.of_json (Message_json.to_json message)) = message))
    [
      Message.system ~description:"rules" "be terse";
      Message.synthetic "note";
      Message.idle "succeeded";
    ];
  (* Unknown variant and bad id are errors, not inventions *)
  assert (
    match
      Message_json.of_string
        "{\"id\":\"msg_x\",\"time\":{\"created\":1},\"type\":\"compaction\"}"
    with
    | Error _ -> true
    | Ok _ -> false);
  assert (
    match
      Message_json.of_string
        "{\"id\":\"bad\",\"time\":{\"created\":1},\"type\":\"user\",\"text\":\"hi\"}"
    with
    | Error _ -> true
    | Ok _ -> false);
  (* --- session store --- *)
  let store = Session_store.create_store () in
  let root = get_ok (Session_store.create store ~title:"Alpha project" ()) in
  let root_id = Session.id root in
  (* Existing id returns the recorded session *)
  let again =
    get_ok (Session_store.create store ~id:root_id ~title:"other" ())
  in
  assert (again == root);
  (* Missing parent is Not_found *)
  assert (
    match Session_store.create store ~parentID:"ses_missing" () with
    | Error (Session_store.Not_found "ses_missing") -> true
    | _ -> false);
  let child =
    get_ok
      (Session_store.create store ~parentID:root_id ~title:"alpha child" ())
  in
  let other = get_ok (Session_store.create store ~title:"Beta" ()) in
  root.Session.time_updated <- 100L;
  child.Session.time_updated <- 300L;
  other.Session.time_updated <- 200L;
  let ids sessions = List.map Session.id sessions in
  (* Default list: desc by time.updated *)
  assert (ids (Session_store.list store ()) = [ Session.id child; Session.id other; root_id ]);
  assert (
    ids (Session_store.list store ~order:Session_store.Asc ())
    = [ root_id; Session.id other; Session.id child ]);
  (* parentID: root only / children *)
  assert (
    ids (Session_store.list store ~parent:Session_store.Root ())
    = [ Session.id other; root_id ]);
  assert (ids (Session_store.children store root_id) = [ Session.id child ]);
  (* search is case-insensitive on title, limit applies *)
  assert (
    ids (Session_store.list store ~search:"ALPHA" ())
    = [ Session.id child; root_id ]);
  assert (ids (Session_store.list store ~limit:1 ()) = [ Session.id child ]);
  (* Messages: append, desc default, type filter, limit *)
  ignore (get_ok (Session_store.append_message store root_id (Message.user "one")));
  ignore
    (get_ok
       (Session_store.append_message store root_id
          (Message.assistant_text ~agent:"build" ~model "two")));
  ignore (get_ok (Session_store.append_message store root_id (Message.user "three")));
  let texts messages = List.map Message.text_of messages in
  assert (
    texts (get_ok (Session_store.messages store root_id ()))
    = [ "three"; "two"; "one" ]);
  assert (
    texts
      (get_ok
         (Session_store.messages store root_id ~order:Session_store.Asc
            ~type_:"user" ()))
    = [ "one"; "three" ]);
  assert (
    texts (get_ok (Session_store.messages store root_id ~limit:1 ()))
    = [ "three" ]);
  assert (
    match Session_store.messages store "ses_missing" () with
    | Error (Session_store.Not_found _) -> true
    | _ -> false);
  (* Remove cascades to children; missing remove errors *)
  assert (get_ok (Session_store.remove store root_id) = ());
  assert (Session_store.get store root_id = None);
  assert (Session_store.get store (Session.id child) = None);
  assert (Session_store.get store (Session.id other) <> None);
  assert (
    match Session_store.remove store root_id with
    | Error (Session_store.Not_found _) -> true
    | _ -> false);
  (* --- refresh_external: another process wrote the store
     (cxu-web terminal TUI child exit) --- *)
  let backend_rows : (string, Session.t) Hashtbl.t = Hashtbl.create 4 in
  let refresh_store = Session_store.create_store () in
  Session_store.set_backend refresh_store
    {
      load = (fun id -> Hashtbl.find_opt backend_rows id);
      load_metadata = (fun id -> Hashtbl.find_opt backend_rows id);
      list =
        (fun ~order:_ ~parent:_ ~search:_ ~directory:_ ~project_id:_
             ~subpath:_ ~archived:_ ~limit:_ -> []);
      save = (fun _ -> true);
      remove = (fun _ -> ());
      message_owner = (fun _ -> None);
    };
  (* Not cached: nothing stale, and no eager load pins it. *)
  assert (
    Session_store.refresh_external refresh_store "ses_absent"
    = `Not_cached);
  assert (not (Session_store.is_cached refresh_store "ses_absent"));
  (* Clean persisted copy: dropped, next get reloads the
     foreign writer's version (pre-TUI snapshot gone). *)
  let msg_web = Message.user "web turn" in
  let msg_tui = Message.user "tui turn" in
  let cached_v1 = Session.create ~title:"before TUI" "ses_refresh" in
  ignore (Session.add_message cached_v1 msg_web);
  Hashtbl.replace backend_rows "ses_refresh" cached_v1;
  (match Session_store.get refresh_store "ses_refresh" with
   | Some loaded -> assert (loaded == cached_v1)
   | None -> assert false);
  let foreign_v2 = Session.create ~title:"after TUI" "ses_refresh" in
  ignore (Session.add_message foreign_v2 msg_web);
  ignore (Session.add_message foreign_v2 msg_tui);
  Hashtbl.replace backend_rows "ses_refresh" foreign_v2;
  assert (
    Session_store.refresh_external refresh_store "ses_refresh"
    = `Forgotten);
  assert (not (Session_store.is_cached refresh_store "ses_refresh"));
  (match Session_store.get refresh_store "ses_refresh" with
   | Some loaded ->
       assert (loaded == foreign_v2);
       assert (
         List.map Message.text_of (Session.history loaded)
         = [ "web turn"; "tui turn" ])
   | None -> assert false);
  (* Dirty local copy (unsaved append): merge-reload keeps
     the local-only message and the live object identity. *)
  ignore
    (Session.add_message foreign_v2 (Message.user "queued locally"));
  let foreign_v3 = Session.create ~title:"after TUI 2" "ses_refresh" in
  ignore (Session.add_message foreign_v3 msg_web);
  ignore (Session.add_message foreign_v3 msg_tui);
  ignore (Session.add_message foreign_v3 (Message.user "tui turn 2"));
  Hashtbl.replace backend_rows "ses_refresh" foreign_v3;
  assert (
    Session_store.refresh_external refresh_store "ses_refresh"
    = `Reloaded);
  (match Session_store.cached refresh_store "ses_refresh" with
   | Some live ->
       assert (live == foreign_v2);
       assert (
         List.map Message.text_of (Session.history live)
         = [ "web turn"; "tui turn"; "tui turn 2"; "queued locally" ])
   | None -> assert false);
  (* Backend row gone + dirty local copy: kept, never dropped
     (it may be the only copy). *)
  ignore
    (Session.add_message foreign_v2 (Message.user "only copy"));
  Hashtbl.remove backend_rows "ses_refresh";
  assert (
    Session_store.refresh_external refresh_store "ses_refresh" = `Kept);
  assert (Session_store.is_cached refresh_store "ses_refresh");
  (* Generic host query routing for the plugin notice. *)
  Plugin_web_proxy.session_refresh_hook := None;
  (match
     Plugin_web_proxy.generic_query ~method_:"POST"
       ~path:"/__plugin-web/session/refresh"
       ~body:{|{"sessionID":"ses_refresh"}|}
   with
   | Some (503, _) -> ()
   | _ -> assert false);
  Plugin_web_proxy.session_refresh_hook :=
    Some (fun id -> "forgotten:" ^ id);
  (match
     Plugin_web_proxy.generic_query ~method_:"POST"
       ~path:"/__plugin-web/session/refresh"
       ~body:{|{"sessionID":"ses_refresh"}|}
   with
   | Some (200, json) ->
       assert (
         Json.find "outcome" json
         = Some (Json.String "forgotten:ses_refresh"))
   | _ -> assert false);
  (match
     Plugin_web_proxy.generic_query ~method_:"POST"
       ~path:"/__plugin-web/session/refresh" ~body:{|{}|}
   with
   | Some (400, _) -> ()
   | _ -> assert false);
  Plugin_web_proxy.session_refresh_hook := None;
  print_endline "test_session_store ok"
