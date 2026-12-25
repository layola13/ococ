(* muse-mode server part: exposes muse_status / muse_memory /
   muse_remember tools to the model. No prompt injection. *)
open Plugin_sdk

(* Prompt rewriting is forbidden: the free-model gateway judges
   prompt shape and rejects modified prompts with 429
   FreeUsageLimitError (2026-12-21). MEMORY/USER are therefore
   NOT injected into the system prompt; the model reads them via
   the muse_memory tool. Hook kept, event returned unchanged. *)
let context_hook event = Ok event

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
            codemode = None;
            permission = None;
            run = (fun ~input:_ ~context:_ -> tool_result (Muse_common.status_text ()));
          };
          {
            name = "muse_memory";
            description =
              "Re-read MEMORY.md / USER.md summaries and paths. Call before answering about the user or past decisions.";
            input = schema [] [];
            codemode = None;
            permission = None;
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
            codemode = None;
            permission = None;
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
