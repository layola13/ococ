(* muse-mode shared state: personal-agent instructions are
   appended while muse mode is on. State file shared by the
   server and tui parts. *)
let state_path () =
  let home = Option.value (Sys.getenv_opt "HOME") ~default:"." in
  Filename.concat home ".config/opencode/muse-mode.json"

let read_on () =
  try
    let ic = open_in (state_path ()) in
    let text = really_input_string ic (in_channel_length ic) in
    close_in ic;
    match Json.parse text with
    | Ok json -> (
        match Json.find "on" json with
        | Some (Json.Bool on) -> on
        | _ -> false)
    | Error _ -> false
  with _ -> false

let write_on on =
  let path = state_path () in
  (try Unix.mkdir (Filename.dirname (Filename.dirname path)) 0o755 with _ -> ());
  (try Unix.mkdir (Filename.dirname path) 0o755 with _ -> ());
  let oc = open_out path in
  output_string oc
    (Json.to_string (Json.Object [ ("on", Json.Bool on) ]));
  close_out oc

(* Personal-agent layer (OpenFuse-inspired, original wording):
   one global conversation, plan first, visible work, goals. *)
let instructions =
  "You are Muse, the user's personal agent. There is exactly \
   one global conversation; everything the user asks lives in \
   it. Settings are changed by dialogue: when the user asks to \
   change model, agent, directory or other settings, call the \
   settings tools instead of telling them to open a picker. \
   For multi-step work, state a short plan first, show progress \
   as you go, and finish with the result. Track durable goals \
   and commitments the user mentions. Explain errors in plain \
   language: what happened, why, and what to do next."
