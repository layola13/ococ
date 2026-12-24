(* split-view shared state: the full layout
   {"on":bool,"direction":"left|right|up|down",
    "session":<other pane session id>,"ratio":20..80,
    "focused":"main|other","maximized":bool}
   in split-view.json under the config dir, written by the
   tui part on every split command, read by the server
   part's session/context hook and by the frontend
   renderer (focused/maximized header state). Old files
   with only on/direction/session read back with
   ratio 50, focused main, maximized false. *)

(* Same resolution as the host (lib/platform.ml
   Paths.config + lib/i18n.ml) and the other cxu parts. *)
let config_dir () =
  (* Unified host/plugin resolution (lib/platform.ml
     Paths.config): OPENCODE_CONFIG_DIR, then
     $XDG_CONFIG_HOME/opencode, then on Win32
     %APPDATA%\opencode (roaming; USERPROFILE\AppData\Roaming
     when APPDATA is unset), then $HOME/.config/opencode,
     and with no home at all a cwd-relative
     .config/opencode instead of crashing. *)
  let env name =
    match Sys.getenv_opt name with
    | Some value when value <> "" -> Some value
    | _ -> None
  in
  match env "OPENCODE_CONFIG_DIR" with
  | Some dir -> dir
  | None -> (
      match env "XDG_CONFIG_HOME" with
      | Some dir -> Filename.concat dir "opencode"
      | None ->
          if Sys.os_type = "Win32" then
            match env "APPDATA" with
            | Some dir -> Filename.concat dir "opencode"
            | None -> (
                match env "USERPROFILE" with
                | Some home ->
                    Filename.concat
                      (Filename.concat
                         (Filename.concat home "AppData")
                         "Roaming")
                      "opencode"
                | None -> (
                    match env "HOME" with
                    | Some home ->
                        Filename.concat
                          (Filename.concat home ".config")
                          "opencode"
                    | None -> ".config/opencode"))
          else
            match env "HOME" with
            | Some home ->
                Filename.concat
                  (Filename.concat home ".config") "opencode"
            | None -> ".config/opencode")

let state_path () =
  match Sys.getenv_opt "CXU_SPLIT_VIEW_STORE" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "split-view.json"

type state = {
  on : bool;
  direction : string; (* left | right | up | down *)
  session : string; (* other pane session id, "" unknown *)
  ratio : int; (* main pane share, 20..80 *)
  focused : string; (* main | other *)
  maximized : bool;
}

let default_state =
  {
    on = false;
    direction = "right";
    session = "";
    ratio = 50;
    focused = "main";
    maximized = false;
  }

let clamp_ratio ratio = max 20 (min 80 ratio)

let valid_direction = function
  | "left" | "right" | "up" | "down" as direction -> direction
  | _ -> "right"

let state_of_json json =
  let string_field name default =
    match Json.find name json with
    | Some (Json.String value) -> value
    | _ -> default
  in
  {
    on = Json.find "on" json = Some (Json.Bool true);
    direction =
      valid_direction (string_field "direction" "right");
    session = string_field "session" "";
    ratio =
      clamp_ratio
        (match Json.find "ratio" json with
         | Some (Json.Number text) ->
             Option.value (int_of_string_opt text) ~default:50
         | _ -> 50);
    focused =
      (match string_field "focused" "main" with
       | "other" -> "other"
       | _ -> "main");
    maximized = Json.find "maximized" json = Some (Json.Bool true);
  }

let json_of_state state =
  Json.Object
    [
      ("on", Json.Bool state.on);
      ("direction", Json.String state.direction);
      ("session", Json.String state.session);
      ("ratio", Json.Number (string_of_int state.ratio));
      ("focused", Json.String state.focused);
      ("maximized", Json.Bool state.maximized);
    ]

let read_state () =
  try
    let ic = open_in_bin (state_path ()) in
    let text = really_input_string ic (in_channel_length ic) in
    close_in ic;
    match Json.parse text with
    | Ok json -> state_of_json json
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
    let tmp = path ^ ".tmp" in
    let oc = open_out_bin tmp in
    output_string oc (Json.to_string (json_of_state state));
    output_string oc "\n";
    close_out oc;
    Unix.rename tmp path
  with _ -> ()

(* Explicit layout update for callers that know the full
   picture (session id, ratio, focus, maximized); omitted
   fields keep their stored values. *)
let record_layout ?on ?direction ?session ?ratio ?focused
    ?maximized () =
  let state = read_state () in
  let state =
    {
      on = Option.value on ~default:state.on;
      direction =
        valid_direction
          (Option.value direction ~default:state.direction);
      session = Option.value session ~default:state.session;
      ratio = clamp_ratio (Option.value ratio ~default:state.ratio);
      focused =
        (match Option.value focused ~default:state.focused with
         | "other" -> "other"
         | _ -> "main");
      maximized =
        Option.value maximized ~default:state.maximized;
    }
  in
  write_state state;
  state

let opposite = function
  | "left" -> "right"
  | "right" -> "left"
  | "up" -> "down"
  | _ -> "up"

(* Record a layout action from the tui part, mirroring the
   host's apply_layout_request transitions: directions
   open, presets reset ratio/maximized, focus toggles the
   focused pane, resize steps the ratio by 5 (20..80),
   maximize/restore flip maximized, reverse swaps sides,
   close actions switch off but keep the last layout for
   read-back/reopen, scroll actions are not layout. *)
let record_action value =
  let state = read_state () in
  let open_with direction =
    write_state
      {
        state with
        on = true;
        direction;
        focused = "main";
        maximized = false;
      }
  in
  match value with
  | "left" | "right" | "up" | "down" -> open_with value
  | "pick-left" -> open_with "right"
  | "pick-right" | "pick" -> open_with "left"
  | "pick-up" -> open_with "down"
  | "pick-down" -> open_with "up"
  | "preset-columns" ->
      write_state
        {
          state with
          on = true;
          direction = "right";
          ratio = 50;
          focused = "main";
          maximized = false;
        }
  | "preset-rows" ->
      write_state
        {
          state with
          on = true;
          direction = "down";
          ratio = 50;
          focused = "main";
          maximized = false;
        }
  | "focus" ->
      if state.on then
        write_state
          {
            state with
            focused =
              (if state.focused = "other" then "main"
               else "other");
          }
  | "maximize" ->
      if state.on then
        write_state { state with maximized = true }
  | "restore" ->
      if state.on then
        write_state { state with maximized = false }
  | "reverse" ->
      if state.on then
        write_state
          { state with direction = opposite state.direction }
  | "resize-grow" ->
      if state.on then
        write_state
          { state with ratio = clamp_ratio (state.ratio + 5) }
  | "resize-shrink" ->
      if state.on then
        write_state
          { state with ratio = clamp_ratio (state.ratio - 5) }
  | "close" | "separate" | "close-live" | "close-other"
  | "close-left" | "close-right" ->
      write_state
        { state with on = false; focused = "main"; maximized = false }
  | "toggle" ->
      write_state
        {
          state with
          on = not state.on;
          focused = "main";
          maximized = false;
        }
  | "scroll-up" | "scroll-down" | "scroll-bottom" -> ()
  | _ -> ()

let actions =
  [
    "left"; "right"; "up"; "down"; "pick-left"; "pick-right";
    "pick-up"; "pick-down"; "pick"; "toggle"; "focus";
    "maximize"; "restore"; "reverse"; "preset-columns";
    "preset-rows"; "resize-grow"; "resize-shrink"; "close";
    "separate"; "close-live"; "close-other"; "close-left";
    "close-right"; "scroll-up"; "scroll-down"; "scroll-bottom";
  ]

let valid_action value = List.mem value actions

let status_lines state =
  [
    Printf.sprintf
      "split-view: %s direction=%s session=%s ratio=%d \
       focused=%s maximized=%b"
      (if state.on then "on" else "off")
      state.direction
      (if state.session = "" then "(none)" else state.session)
      state.ratio state.focused state.maximized;
    Json.to_string (json_of_state state);
  ]

let command_names =
  [
    ("cxu-splitview", "Split view: layout action or status");
    ("cxu-splitview-status", "Read back the split layout");
  ]

(* Read-back / update exec for panels and CLI:
   - "" or "status": the stored layout, human + JSON
   - a layout action ("right", "focus", "maximize", ...):
     record it, then read back
   - key=value pairs (on=true direction=left session=<id>
     ratio=60 focused=other maximized=false) or a JSON
     object with those fields: merge, store, read back *)
let exec name input =
  let input = String.trim input in
  let apply_pairs pairs =
    let get key = List.assoc_opt key pairs in
    let bool_of = function
      | Some "true" -> Some true
      | Some "false" -> Some false
      | _ -> None
    in
    record_layout ?on:(bool_of (get "on"))
      ?direction:(get "direction") ?session:(get "session")
      ?ratio:
        (match get "ratio" with
         | Some text -> int_of_string_opt text
         | None -> None)
      ?focused:(get "focused")
      ?maximized:(bool_of (get "maximized"))
      ()
  in
  match name with
  | "cxu-splitview-status" | "cxu-split-status" ->
      Ok (status_lines (read_state ()))
  | "cxu-splitview" | "cxu-split" ->
      if input = "" || input = "status" then
        Ok (status_lines (read_state ()))
      else if String.length input > 0 && input.[0] = '{' then
        match Json.parse input with
        | Ok json ->
            let merged = state_of_json json in
            (* fields absent from the object keep stored
               values: state_of_json defaults would clobber
               them, so only take present fields *)
            let present field = Json.find field json <> None in
            let state =
              record_layout
                ?on:(if present "on" then Some merged.on else None)
                ?direction:
                  (if present "direction" then
                     Some merged.direction
                   else None)
                ?session:
                  (if present "session" then Some merged.session
                   else None)
                ?ratio:
                  (if present "ratio" then Some merged.ratio
                   else None)
                ?focused:
                  (if present "focused" then Some merged.focused
                   else None)
                ?maximized:
                  (if present "maximized" then
                     Some merged.maximized
                   else None)
                ()
            in
            Ok (status_lines state)
        | Error error ->
            Error
              ("split layout parse failed: "
              ^ Json.error_to_string error)
      else
        let words =
          String.split_on_char ' ' input
          |> List.filter (fun word -> word <> "")
        in
        if
          List.for_all
            (fun word -> String.contains word '=')
            words
          && words <> []
        then
          let pairs =
            List.filter_map
              (fun word ->
                match String.index_opt word '=' with
                | Some index ->
                    Some
                      ( String.sub word 0 index,
                        String.sub word (index + 1)
                          (String.length word - index - 1) )
                | None -> None)
              words
          in
          let known =
            [ "on"; "direction"; "session"; "ratio"; "focused";
              "maximized" ]
          in
          let bad =
            List.find_opt
              (fun (key, value) ->
                (not (List.mem key known))
                || (key = "direction"
                    && not
                         (List.mem value
                            [ "left"; "right"; "up"; "down" ]))
                || (key = "focused"
                    && not (List.mem value [ "main"; "other" ]))
                || ((key = "on" || key = "maximized")
                    && not (List.mem value [ "true"; "false" ]))
                || (key = "ratio"
                    && int_of_string_opt value = None))
              pairs
          in
          (match bad with
           | Some (key, value) ->
               Error
                 (Printf.sprintf
                    "invalid split field %s=%s (fields: %s)" key
                    value (String.concat " " known))
           | None -> Ok (status_lines (apply_pairs pairs)))
        else if valid_action input then begin
          record_action input;
          Ok (status_lines (read_state ()))
        end
        else
          Error
            (Printf.sprintf "unknown split action %S (actions: %s)"
               input (String.concat " " actions))
  | other -> Error ("unknown split command: " ^ other)
