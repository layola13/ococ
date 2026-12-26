(* priten-rule server part: hooks only, no tools ever, so
   the model tool surface and prompt shape are unchanged
   with the plugin present or absent. Counting and the
   handoff spawn ride existing generic hooks:
   session experimental.step (inject instruction at the
   threshold), tool execute.after (HANDOFF.md written ->
   spawn + select the fresh session). *)
open Plugin_sdk

let spawn_handoff cfg state =
  if not cfg.Priten_common.auto_spawn then
    Error "auto-spawn off in config"
  else
    match Priten_common.ensure_handoff cfg state with
    | Error message -> Error message
    | Ok _path -> (
        match
          session_spawn
            ~directory:(Priten_common.project_root ())
            ~prompt:"阅读 HANDOFF.md 继续执行"
            ?model:(Priten_common.spawn_model cfg)
            ~title:"priten handoff" ~background:true ()
        with
        | Error message -> Error message
        | Ok result -> (
            match Json.find "sessionID" result with
            | Some (Json.String session_id) ->
                ignore
                  (publish_tui_event ~type_:"tui.session.select"
                     (Json.Object
                        [ ("sessionID", Json.String session_id) ]));
                ignore
                  (publish_tui_event ~type_:"tui.toast.show"
                     (Json.Object
                        [
                          ( "title",
                            Json.String "priten-rule handoff" );
                          ( "message",
                            Json.String
                              "已接近 100 次上限，HANDOFF.md 已写好，\
                               已自动新开会话续接" );
                          ("variant", Json.String "success");
                        ]));
                Ok session_id
            | _ -> Error "session.spawn returned no sessionID"))

let maybe_spawn cfg state =
  if state.Priten_common.spawned then ()
  else
    match spawn_handoff cfg state with
    | Ok _ ->
        ignore
          (Priten_common.update_session state.session_id (fun s ->
               { s with spawned = true }))
    | Error message ->
        ignore
          (publish_tui_event ~type_:"tui.toast.show"
             (Json.Object
                [
                  ("title", Json.String "priten-rule handoff failed");
                  ( "message",
                    Json.String
                      (message
                     ^ "；请手动新开会话，首句发送：阅读 \
                        HANDOFF.md 继续执行") );
                  ("variant", Json.String "error");
                ]))

let step_hook =
  {
    domain = "session";
    name = "experimental.step";
    provider_id = None;
    run =
      (fun event ->
        let cfg = Priten_common.load_config_cached () in
        if not cfg.enabled then Ok event
        else if
          (* child sessions (swarm workers, subagents) are not
             the user's conversation: counting them would spawn
             a handoff and select it in the TUI mid-wave *)
          match Json.find "parentID" event with
          | Some (Json.String parent) -> parent <> ""
          | _ -> false
        then Ok event
        else
          match Json.find "sessionID" event with
          | Some (Json.String session_id) ->
              let state =
                Priten_common.update_session session_id (fun s ->
                    { s with steps = s.steps + 1 })
              in
              if state.spawned then Ok event
              else if state.steps >= Priten_common.hard_cap cfg
              then begin
                (* model never wrote HANDOFF.md: skeleton +
                   spawn now, still before the 100 cap *)
                maybe_spawn cfg state;
                Ok event
              end
              else if
                state.steps >= cfg.threshold && not state.requested
              then begin
                let state =
                  Priten_common.update_session session_id (fun s ->
                      { s with requested = true })
                in
                let message =
                  Json.Object
                    [
                      ( "text",
                        Json.String
                          (Priten_common.handoff_instruction cfg
                             state) );
                      ( "description",
                        Json.String "priten-rule handoff" );
                    ]
                in
                let fields =
                  match event with
                  | Json.Object fields ->
                      List.filter
                        (fun (name, _) -> name <> "messages")
                        fields
                  | _ -> []
                in
                Ok
                  (Json.Object
                     (fields
                     @ [ ("messages", Json.Array [ message ]) ]))
              end
              else Ok event
          | _ -> Ok event);
  }

let tool_after_hook =
  {
    domain = "tool";
    name = "execute.after";
    provider_id = None;
    run =
      (fun event ->
        let cfg = Priten_common.load_config_cached () in
        if cfg.enabled then begin
          match Json.find "sessionID" event with
          | Some (Json.String session_id) ->
              let state =
                Priten_common.update_session session_id (fun s ->
                    { s with tools = s.tools + 1 })
              in
              let status =
                match Json.find "status" event with
                | Some (Json.String s) -> s
                | _ -> ""
              in
              let input_text =
                match Json.find "input" event with
                | Some input -> Json.to_string input
                | None -> ""
              in
              if
                state.requested && not state.spawned
                && status = "completed"
                && Priten_common.contains input_text "HANDOFF.md"
              then maybe_spawn cfg state
          | _ -> ()
        end;
        Ok event);
  }

let () =
  serve_server
    {
      (default_server ~id:"priten-rule") with
      needs_state = false;
      hooks = [ step_hook; tool_after_hook ];
      tools = [];
    }
