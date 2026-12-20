(* codex-skin frontend renderer: the plugin's own TUI process,
   reproducing the Muse TUI layout cell by cell (see
   CODEX-TUI-PARITY.md for the item-by-item comparison against
   codex-rs/tui). 2-column gutter throughout: user "› ",
   assistant/reasoning/tool "• ", error "■ ", sub-lines "  └ ",
   continuations 2 spaces. Composer frameless with filled
   background and blank rows above/below, "›" first row only.
   Footer: hints left, statusline right, 2-column margins.
   Working: "• Working (Ns • esc to interrupt)".
   ctrl+t toggles transcript (full tool output), ctrl+p the
   shortcuts overlay. *)
open Plugin_sdk

let started = ref false
let transcript = ref false
let shortcuts = ref false
let working_since = ref None

let accent = "99;168;248" (* style.rs dark accent #63A8F8 *)
let dim_fg = "138;138;138"
let base = "230;230;230"
let red = "224;108;96"
let green = "76;175;125"
let yellow = "217;161;59"

let dim text = "\027[2m" ^ text ^ "\027[0m"
let bold text = "\027[1m" ^ text ^ "\027[0m"
let italic_dim text = "\027[2;3m" ^ text ^ "\027[0m"
let fg rgb text = fe_style ~fg:rgb text
let no_color = Sys.getenv_opt "NO_COLOR" <> None

(* user/composer fill: unknown-bg fallback #444444 (style.rs) *)
let filled width text =
  let padded = fe_pad width text in
  if no_color then padded else "\027[48;2;68;68;68m" ^ padded ^ "\027[0m"

let home_relative directory =
  match Sys.getenv_opt "HOME" with
  | Some home
    when String.length directory >= String.length home
         && String.sub directory 0 (String.length home) = home ->
      "~" ^ String.sub directory (String.length home)
              (String.length directory - String.length home)
  | _ -> directory

let header_lines ~width json =
  let version = fe_string "version" json in
  let directory = home_relative (fe_string "directory" json) in
  [
    "";
    fe_pad width
      ("  " ^ fg accent ">_ " ^ bold "OpenAI Codex"
      ^ dim (" (v" ^ version ^ ")"));
    fe_pad width (dim ("     " ^ fe_truncate (max 1 (width - 5)) directory));
    "";
    fe_pad width
      (dim "  To get started, describe a task or try one of these commands:");
    "";
    fe_pad width ("  /init" ^ dim " - create an AGENTS.md file with instructions for Codex");
    fe_pad width ("  /status" ^ dim " - show current session configuration and token usage");
    fe_pad width ("  /permissions" ^ dim " - choose what Codex is allowed to do");
    fe_pad width ("  /model" ^ dim " - choose what model and reasoning effort to use");
    fe_pad width ("  /review" ^ dim " - review my current changes and find issues");
    "";
  ]

let wrap_prefixed ~width ~first ~cont ~style text =
  let body_width = max 10 (width - 2) in
  let lines =
    String.split_on_char '\n' text
    |> List.concat_map (fun line ->
           if line = "" then [ "" ] else fe_wrap body_width line)
  in
  List.mapi
    (fun i line ->
      fe_pad width ((if i = 0 then first else cont) ^ style line))
    lines

let entry_lines ~width (kind, text) =
  let text = String.trim text in
  if text = "" then []
  else
    match kind with
    | "user" ->
        let lines =
          wrap_prefixed ~width ~first:(bold (dim "› ")) ~cont:"  "
            ~style:(fun l -> l) text
        in
        filled width "" :: List.map (filled width) lines
        @ [ filled width ""; "" ]
    | "assistant" ->
        wrap_prefixed ~width ~first:(dim "• ") ~cont:"  "
          ~style:(fun l -> l) text
        @ [ "" ]
    | "reasoning" ->
        wrap_prefixed ~width ~first:(dim "• ") ~cont:"  "
          ~style:italic_dim text
        @ [ "" ]
    | "error" ->
        (* error: ■ prefix, continuations at column 0, all red *)
        let lines =
          String.split_on_char '\n' text
          |> List.concat_map (fun line ->
                 if line = "" then [ "" ]
                 else fe_wrap (max 10 (width - 2)) line)
        in
        List.mapi
          (fun i line ->
            fe_pad width (fg red ((if i = 0 then "■ " else "") ^ line)))
          lines
        @ [ "" ]
    | "tool" ->
        let lines = String.split_on_char '\n' text in
        let head = match lines with h :: _ -> h | [] -> "" in
        let rest = match lines with _ :: r -> r | [] -> [] in
        let shown, hidden =
          if !transcript || List.length rest <= 3 then (rest, 0)
          else
            ( List.filteri (fun i _ -> i < 3) rest,
              List.length rest - 3 )
        in
        [ fe_pad width (fg green (bold "•") ^ " " ^ bold head) ]
        @ List.mapi
            (fun i line ->
              fe_pad width
                (dim ((if i = 0 then "  └ " else "    ") ^ line)))
            shown
        @ (if hidden > 0 then
             [
               fe_pad width
                 (dim
                    (Printf.sprintf
                       "    … +%d lines (ctrl+t to view transcript)"
                       hidden));
             ]
           else [])
        @ [ "" ]
    | _ ->
        wrap_prefixed ~width ~first:(dim "• ") ~cont:"  "
          ~style:(fun l -> l) text
        @ [ "" ]

let elapsed_text seconds =
  let s = int_of_float seconds in
  if s < 60 then Printf.sprintf "%ds" s
  else if s < 3600 then Printf.sprintf "%dm %02ds" (s / 60) (s mod 60)
  else Printf.sprintf "%dh %02dm %02ds" (s / 3600) (s mod 3600 / 60) (s mod 60)

let render json =
  let width = max 20 (fe_int "width" json) in
  if fe_bool "reset" json then started := false;
  let header =
    if !started then [] else (started := true; header_lines ~width json)
  in
  let settled =
    header
    @ List.concat_map (entry_lines ~width) (fe_entries "settled" json)
  in
  let live =
    List.concat_map (entry_lines ~width) (fe_entries "live" json)
  in
  let running = fe_bool "running" json in
  let now =
    match Json.find "now" json with
    | Some (Json.Number n) ->
        float_of_string_opt n |> Option.value ~default:0.
    | _ -> 0.
  in
  (match (running, !working_since) with
   | true, None -> working_since := Some now
   | false, _ -> working_since := None
   | _ -> ());
  let working =
    if running then
      let elapsed =
        match !working_since with
        | Some since -> elapsed_text (now -. since)
        | None -> "0s"
      in
      (* bullet blink 600ms • ↔ ◦ (motion.rs non-truecolor) *)
      let bullet =
        if int_of_float (now /. 0.6) mod 2 = 0 then "•" else dim "◦"
      in
      [
        fe_pad width
          (bullet ^ " Working "
          ^ dim ("(" ^ elapsed ^ " • ")
          ^ bold "esc"
          ^ dim " to interrupt)");
        "";
      ]
    else []
  in
  let overlay =
    if !shortcuts then
      [
        fe_pad width (bold "Keyboard shortcuts");
        fe_pad width (dim "  enter" ^ "  submit (steer while running)");
        fe_pad width (dim "  tab" ^ "  queue message while running");
        fe_pad width (dim "  esc" ^ "  interrupt / edit previous message");
        fe_pad width (dim "  ctrl+c" ^ "  interrupt / quit");
        fe_pad width (dim "  ctrl+t" ^ "  transcript (full tool output)");
        fe_pad width (dim "  /opencode" ^ "  back to opencode frontend");
        "";
      ]
    else []
  in
  let input = fe_string "input" json in
  let cursor = fe_int "cursor" json in
  let shell = fe_bool "shell" json in
  let inner = max 10 (width - 3) in
  let logical =
    if input = "" then [ "" ]
    else
      String.split_on_char '\n' input
      |> List.concat_map (fun line ->
             if line = "" then [ "" ] else fe_wrap inner line)
  in
  let max_rows = 6 in
  let shown_rows, hidden_above =
    let n = List.length logical in
    if n <= max_rows then (logical, false)
    else (List.filteri (fun i _ -> i >= n - max_rows) logical, true)
  in
  let prompt_glyph =
    if shell then fg "255;135;135" (bold "!") else bold "›"
  in
  let composer_rows =
    List.mapi
      (fun i line ->
        let prefix =
          if i = 0 && not hidden_above then prompt_glyph ^ " " else "  "
        in
        let body =
          if input = "" then dim "Ask Codex to do anything" else line
        in
        filled width (prefix ^ body))
      shown_rows
  in
  let composer = filled width "" :: composer_rows @ [ filled width "" ] in
  let cursor_row =
    List.length working + List.length overlay + 1
    + (List.length shown_rows - 1)
  in
  let cursor_col =
    if input = "" then 2
    else
      let last = List.nth shown_rows (List.length shown_rows - 1) in
      ignore cursor;
      2 + fe_width last
  in
  let pending = fe_int "pending" json in
  let left =
    if fe_bool "exitArmed" json then bold "ctrl+c" ^ dim " again to quit"
    else if running && input <> "" then
      bold "tab" ^ dim " to queue message"
    else if running then bold "esc" ^ dim " to interrupt"
    else if pending > 0 then
      dim (string_of_int pending ^ " queued · ") ^ bold "?"
      ^ dim " for shortcuts"
    else bold "?" ^ dim " for shortcuts"
  in
  let right =
    fg "86;182;194" (fe_string "model" json)
    ^ dim " · "
    ^ fg green (home_relative (fe_string "directory" json))
  in
  let footer_line =
    let left_w = fe_width left and right_w = fe_width right in
    let gap = max 1 (width - 4 - left_w - right_w) in
    fe_pad width ("  " ^ left ^ String.make gap ' ' ^ right ^ "  ")
  in
  ignore yellow;
  {
    settled;
    live;
    footer = working @ overlay @ composer @ [ footer_line ];
    cursor_row;
    cursor_col;
  }

let () =
  serve_frontend ~name:"codex"
    ~exit_slashes:[ "opencode"; "codex-skin"; "codex-off" ]
    ~keys:[ "ctrl+t"; "ctrl+p" ] ~render
    ~on_key:(fun key _ ->
      (match key with
       | "ctrl+t" -> transcript := not !transcript
       | "ctrl+p" -> shortcuts := not !shortcuts
       | _ -> ());
      "repaint")
