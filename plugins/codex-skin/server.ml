(* codex-skin server part: session/context hook that, while the
   prompt toggle is on, replaces the assembled system prompt with
   the Codex-style prompt and rewrites tool descriptions in
   Codex style. Toggle state is shared with the tui part through
   codex_skin_common's state file. *)

open Plugin_sdk

let context_hook event =
  let state = Codex_skin_common.read_state () in
  if not state.prompt then Ok event
  else
    let tools =
      match Json.find "tools" event with
      | Some (Json.Array items) ->
          Json.Array
            (List.map
               (fun item ->
                 match Json.find "name" item with
                 | Some (Json.String name) -> (
                     match
                       List.assoc_opt name
                         Codex_skin_common.tool_descriptions
                     with
                     | Some description ->
                         Json.Object
                           [
                             ("name", Json.String name);
                             ("description", Json.String description);
                           ]
                     | None -> item)
                 | _ -> item)
               items)
      | other -> Option.value other ~default:(Json.Array [])
    in
    Ok
      (Json.Object
         [
           ( "sessionID",
             Option.value (Json.find "sessionID" event) ~default:Json.Null );
           ( "agent",
             Option.value (Json.find "agent" event) ~default:Json.Null );
           ( "system",
             Json.Array
               [ Json.String Codex_skin_common.system_prompt ] );
           ("tools", tools);
         ])

let () =
  serve_server
    {
      (default_server ~id:"codex-skin") with
      hooks =
        [
          {
            domain = "session";
            name = "context";
            provider_id = None;
            run = context_hook;
          };
        ];
      commands =
        [
          {
            name = "codex-prompt";
            description =
              Some "Toggle the Codex system/tool prompt assembly";
            run =
              (fun _invocation ->
                let state = Codex_skin_common.read_state () in
                Codex_skin_common.write_state
                  { state with prompt = not state.prompt };
                Ok ());
          };
        ];
    }
