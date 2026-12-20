(* muse-mode server part: while muse mode is on, appends the
   personal-assistant instruction layer + MEMORY/USER summaries
   via session/context, and exposes muse_status / muse_memory /
   muse_remember tools to the model. *)
open Plugin_sdk

let context_hook event =
  if not (Muse_common.read_on ()) then Ok event
  else
    let instructions = Muse_common.instructions () in
    let system =
      match Json.find "system" event with
      | Some (Json.Array parts) ->
          Json.Array (parts @ [ Json.String instructions ])
      | _ -> Json.Array [ Json.String instructions ]
    in
    Ok
      (Json.Object
         [
           ( "sessionID",
             Option.value (Json.find "sessionID" event) ~default:Json.Null );
           ( "agent",
             Option.value (Json.find "agent" event) ~default:Json.Null );
           ("system", system);
           ( "tools",
             Option.value (Json.find "tools" event)
               ~default:(Json.Array []) );
         ])

let tool_result text =
  Ok (Json.Object [ ("content", Json.String text) ])

let schema properties required =
  Some
    (Json.Object
       [
         ("type", Json.String "object");
         ("properties", Json.Object properties);
         ( "required",
           Json.Array (List.map (fun k -> Json.String k) required) );
       ])

let () =
  serve_server
    {
      (default_server ~id:"muse-mode") with
      hooks =
        [
          {
            domain = "session";
            name = "context";
            provider_id = None;
            run = context_hook;
          };
        ];
      tools =
        [
          {
            name = "muse_status";
            description =
              "Report muse mode status: single global conversation and MEMORY/USER load state.";
            input = schema [] [];
            run = (fun ~input:_ ~context:_ -> tool_result (Muse_common.status_text ()));
          };
          {
            name = "muse_memory";
            description =
              "Re-read MEMORY.md / USER.md summaries and paths. Call before answering about the user or past decisions.";
            input = schema [] [];
            run =
              (fun ~input:_ ~context:_ ->
                tool_result
                  (Muse_common.memory_text (Muse_common.load_memory ())));
          };
          {
            name = "muse_remember";
            description =
              "Save one durable note (preference, fact, decision, commitment) to MEMORY.md. Never save credentials.";
            input =
              schema
                [
                  ( "text",
                    Json.Object
                      [
                        ("type", Json.String "string");
                        ("description", Json.String "The note to remember");
                      ] );
                ]
                [ "text" ];
            run =
              (fun ~input ~context:_ ->
                match Json.find "text" input with
                | Some (Json.String text) -> (
                    match Muse_common.remember text with
                    | Ok path ->
                        tool_result
                          ("Remembered in " ^ path ^ ": " ^ String.trim text)
                    | Error message -> Error message)
                | _ -> Error "muse_remember requires a text argument");
          };
        ];
    }
