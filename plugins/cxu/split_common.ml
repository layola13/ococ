(* split-view shared state: {"on":bool,"direction":...,
   "session":...} in ~/.config/opencode/split-view.json,
   written by the tui part on every split command, read by the
   server part's session/context hook. *)

let home_dir () = Option.value (Sys.getenv_opt "HOME") ~default:"."

let state_path () =
  Filename.concat (home_dir ()) ".config/opencode/split-view.json"

type state = { on : bool; direction : string; session : string }

let default_state = { on = false; direction = "right"; session = "" }

let read_state () =
  try
    let ic = open_in (state_path ()) in
    let text = really_input_string ic (in_channel_length ic) in
    close_in ic;
    match Json.parse text with
    | Ok json ->
        {
          on = Json.find "on" json = Some (Json.Bool true);
          direction =
            (match Json.find "direction" json with
             | Some (Json.String value) -> value
             | _ -> "right");
          session =
            (match Json.find "session" json with
             | Some (Json.String value) -> value
             | _ -> "");
        }
    | Error _ -> default_state
  with _ -> default_state

let write_state state =
  let path = state_path () in
  let rec mkdir_p dir =
    if dir = "" || dir = "." || Sys.file_exists dir then ()
    else begin
      mkdir_p (Filename.dirname dir);
      try Unix.mkdir dir 0o755 with _ -> ()
    end
  in
  mkdir_p (Filename.dirname path);
  try
    let oc = open_out path in
    output_string oc
      (Json.to_string
         (Json.Object
            [
              ("on", Json.Bool state.on);
              ("direction", Json.String state.direction);
              ("session", Json.String state.session);
            ]));
    close_out oc
  with _ -> ()

(* Record a layout action from the tui part: directions open,
   close/opencode close, toggle flips, the rest keep state. *)
let record_action value =
  let state = read_state () in
  match value with
  | "left" | "right" | "up" | "down" ->
      write_state { state with on = true; direction = value }
  | "pick-left" ->
      write_state { state with on = true; direction = "left" }
  | "pick-right" | "pick" ->
      write_state { state with on = true; direction = "right" }
  | "pick-up" -> write_state { state with on = true; direction = "up" }
  | "pick-down" ->
      write_state { state with on = true; direction = "down" }
  | "preset-columns" ->
      write_state { state with on = true; direction = "right" }
  | "preset-rows" ->
      write_state { state with on = true; direction = "down" }
  | "close" | "separate" | "close-live" | "close-other"
  | "close-left" | "close-right" ->
      write_state { state with on = false }
  | "toggle" -> write_state { state with on = not state.on }
  | _ -> ()
