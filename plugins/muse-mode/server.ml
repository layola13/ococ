(* muse-mode server part: appends personal-agent instructions
   via session/context while muse mode is on. *)
open Plugin_sdk

let context_hook event =
  if not (Muse_common.read_on ()) then Ok event
  else
    let system =
      match Json.find "system" event with
      | Some (Json.Array parts) ->
          Json.Array (parts @ [ Json.String Muse_common.instructions ])
      | _ -> Json.Array [ Json.String Muse_common.instructions ]
    in
    Ok
      (Json.Object
         [
           ("sessionID", Option.value (Json.find "sessionID" event) ~default:Json.Null);
           ("agent", Option.value (Json.find "agent" event) ~default:Json.Null);
           ("system", system);
           ("tools", Option.value (Json.find "tools" event) ~default:(Json.Array []));
         ])

let () =
  serve_server
    {
      (default_server ~id:"muse-mode") with
      hooks =
        [ { domain = "session"; name = "context"; provider_id = None; run = context_hook } ];
    }
