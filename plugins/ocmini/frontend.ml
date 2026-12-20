(* ocmini frontend renderer: the plugin's own TUI process.
   Waterfall scrollback, single-line horizontally-scrolling
   composer, Working yoyo, info line last at the bottom.
   ctrl+t toggles thinking display for subsequent entries. *)
open Plugin_sdk

let show_thinking = ref true
let started = ref false

let muted = "138;138;138"
let base = "230;230;230"
let err = "240;100;100"

let entry_lines ~width (kind, text) =
  let text = String.trim text in
  if text = "" then []
  else
    match kind with
    | "reasoning" when not !show_thinking -> []
    | _ ->
        let body, fg =
          match kind with
          | "user" -> ("› " ^ text, base)
          | "reasoning" ->
              ( (if String.length text >= 9
                    && String.sub text 0 9 = "Thinking:"
                 then text
                 else "Thinking: " ^ text),
                muted )
          | "error" -> (text, err)
          | "tool" | "system" | "summary" -> (text, muted)
          | _ -> (text, base)
        in
        String.split_on_char '\n' body
        |> List.concat_map (fun line ->
               if line = "" then [ "" ]
               else
                 fe_wrap width line
                 |> List.map (fun l -> fe_pad width (fe_style ~fg l)))

let input_window ~width input cursor =
  let chars = fe_codepoints input in
  let flat =
    List.map
      (fun (cp, ch) -> if cp = 10 || cp = 13 then "⏎" else ch)
      chars
  in
  let arr = Array.of_list flat in
  let count = Array.length arr in
  let cursor = max 0 (min count cursor) in
  let widths = Array.map fe_width arr in
  let prefix = Array.make (count + 1) 0 in
  for i = 0 to count - 1 do
    prefix.(i + 1) <- prefix.(i) + widths.(i)
  done;
  let avail = max 1 (width - 2) in
  if prefix.(count) <= avail then
    (String.concat "" flat, 2 + prefix.(cursor))
  else begin
    let budget = max 1 (avail - 1) in
    let lo = ref cursor in
    while !lo > 0 && prefix.(cursor) - prefix.(!lo - 1) <= budget do
      decr lo
    done;
    let hi = ref cursor in
    while !hi < count && prefix.(!hi + 1) - prefix.(!lo) <= budget do
      incr hi
    done;
    ( Array.sub arr !lo (!hi - !lo) |> Array.to_list
      |> String.concat "",
      2 + (prefix.(cursor) - prefix.(!lo)) )
  end

let render json =
  let width = max 20 (fe_int "width" json) in
  let reset = fe_bool "reset" json in
  if reset then started := false;
  let header =
    if !started then []
    else begin
      started := true;
      [
        fe_pad width
          (fe_style ~fg:muted
             "mini · 单一全局对话 · /opencode 切回 · ctrl+t thinking");
      ]
    end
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
    | Some (Json.Number n) -> float_of_string_opt n |> Option.value ~default:0.
    | _ -> 0.
  in
  let working =
    if running then
      let dots = [| "."; ".."; "..."; ".." |].(int_of_float (now *. 3.) mod 4) in
      [ fe_pad width (fe_style ~fg:muted ("Working" ^ dots)) ]
    else []
  in
  let input = fe_string "input" json in
  let cursor = fe_int "cursor" json in
  let input_line, cursor_col =
    if input = "" then
      ( fe_pad width
          ("> "
          ^ fe_style ~fg:muted
              "Ask anything, / for commands, or say 切换到 ember 模型 / 帮助…"),
        2 )
    else
      let shown, col = input_window ~width input cursor in
      (fe_pad width ("> " ^ shown), col)
  in
  let notice = fe_string "notice" json in
  let pending = fe_int "pending" json in
  let model =
    let provider = fe_string "provider" json in
    let model = fe_string "model" json in
    let variant = fe_string "variant" json in
    (if provider = "" then model else provider ^ "/" ^ model)
    ^ if variant = "" then "" else "#" ^ variant
  in
  let info =
    String.concat " · "
      ((if fe_bool "exitArmed" json then [ "Press ctrl+c again to exit" ]
        else if notice <> "" then [ notice ]
        else if pending > 0 then [ string_of_int pending ^ " pending" ]
        else [])
      @ (if fe_bool "shell" json then [ "Shell" ] else [])
      @ [ model; fe_string "agent" json; fe_string "directory" json;
          fe_string "tokens" json ])
  in
  let footer =
    working @ [ input_line; fe_pad width (fe_style ~fg:muted (fe_truncate width info)) ]
  in
  {
    settled;
    live;
    footer;
    cursor_row = List.length working;
    cursor_col;
  }

let () =
  serve_frontend ~name:"mini" ~exit_slashes:[ "opencode" ]
    ~keys:[ "ctrl+t" ] ~render
    ~on_key:(fun key _ ->
      if key = "ctrl+t" then show_thinking := not !show_thinking;
      "repaint")
