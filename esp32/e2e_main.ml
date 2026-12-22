(* esp32 P0 end-to-end smoke: one host, one prompt, real free model.
   Run with a prepared root containing AGENTS.md memory and a
   project file the model must find via tools. *)

open Ocaml_opencode_lib

let () =
  let root =
    match Sys.argv.(1) with
    | a when a <> "" -> a
    | _ -> "/tmp/opencode/esp32-e2e-root"
    | exception _ -> "/tmp/opencode/esp32-e2e-root"
  in
  let cwd = Filename.concat root "projects/demo" in
  let events = ref [] in
  let on_event ev =
    events := ev :: !events;
    match ev with
    | Session_runner.Assistant_message { message; _ } ->
        let text =
          match message with
          | Message.Assistant m ->
              m.content
              |> List.filter_map (function
                   | Message.Text part -> Some part.text | _ -> None)
              |> String.concat ""
          | _ -> ""
        in
        Printf.printf "ASSISTANT: %s\n%!" text
    | Session_runner.Idle { outcome; error; _ } ->
        Printf.printf "IDLE outcome=%s error=%s\n%!" outcome
          (match error with
           | Some e -> e.Message.type_ ^ ": " ^ e.message
           | None -> "")
    | _ -> ()
  in
  let app_name = Sys.getenv_opt "ESP32_APP_NAME" in
  let host =
    Esp32_host.create ~root ~cwd ~on_event ?app_name
      ~ask:(fun req ->
        Printf.printf "ASK %s %s -> Once\n%!" req.Permission.action
          (String.concat "," req.Permission.resources);
        (Permission.Once, None))
      ()
  in
  Printf.printf "session=%s\n%!" (Esp32_host.session_id host);
  let prompt =
    match Sys.getenv_opt "ESP32_PROMPT" with
    | Some p when p <> "" -> p
    | _ ->
        "Read the file notes.txt in this project and tell me the secret word. "
        ^ "Then append one line 'visited/<secret>' to AGENTS.md under "
        ^ "Memory notes using the edit tool."
  in
  (match Esp32_host.prompt host prompt with
   | Ok Session_runner.Succeeded -> Printf.printf "RESULT succeeded\n%!"
   | Ok outcome ->
       Printf.printf "RESULT %s\n%!"
         (Session_runner.outcome_to_string outcome)
   | Error msg -> Printf.printf "RESULT error: %s\n%!" msg);
  ignore (Esp32_host.save host);
  let hist = Esp32_host.history host in
  Printf.printf "history messages: %d\n%!" (List.length hist);
  let tools_used =
    hist
    |> List.concat_map (function
         | Message.Assistant m ->
             List.filter_map
               (function
                 | Message.Tool part -> Some part.name | _ -> None)
               m.content
         | _ -> [])
  in
  Printf.printf "tools used: %s\n%!"
    (String.concat "," (List.sort_uniq String.compare tools_used));
  let agents_path = Filename.concat root "AGENTS.md" in
  (match
     (try
        let ic = open_in_bin agents_path in
        Fun.protect ~finally:(fun () -> close_in_noerr ic) (fun () ->
            really_input_string ic (in_channel_length ic))
      with _ -> "")
   with
   | text when String.length text > 0 ->
       Printf.printf "AGENTS.md after:\n%s\n%!" text
   | _ -> Printf.printf "AGENTS.md missing/empty\n%!");
  exit 0
