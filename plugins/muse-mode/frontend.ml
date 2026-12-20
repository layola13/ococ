(* muse-mode frontend renderer: the plugin's own TUI process.
   Personal-assistant surface over one global conversation:
   banner card, 你/Muse labelled transcript, boxed composer,
   memory/goal status footer. ctrl+p toggles the memory panel
   in the footer; ctrl+t toggles thinking display. *)
open Plugin_sdk

let show_thinking = ref true
let show_memory = ref false
let started = ref false

let accent = "167;139;250"
let muted = "150;150;160"
let base = "235;235;240"
let err = "240;100;100"

let memory_summary () =
  let memory = Muse_common.load_memory () in
  Muse_common.memory_text memory

let entry_lines ~width (kind, text) =
  let text = String.trim text in
  if text = "" then []
  else
    match kind with
    | "reasoning" when not !show_thinking -> []
    | _ ->
        let label, fg =
          match kind with
          | "user" -> ("你", accent)
          | "assistant" -> ("Muse", accent)
          | "reasoning" -> ("思考", muted)
          | "tool" -> ("工具", muted)
          | "error" -> ("出错", err)
          | _ -> ("系统", muted)
        in
        let indent = String.make (fe_width label + 2) ' ' in
        let body_width = max 10 (width - fe_width indent) in
        let lines =
          String.split_on_char '\n' text
          |> List.concat_map (fun line ->
                 if line = "" then [ "" ] else fe_wrap body_width line)
        in
        List.mapi
          (fun i line ->
            fe_pad width
              ((if i = 0 then fe_style ~fg ~bold:true (label ^ "  ")
                else indent)
              ^ fe_style ~fg:(if kind = "error" then err else base) line))
          lines
        @ [ "" ]

let banner ~width json =
  let rule = String.concat "" (List.init (max 0 (width - 2)) (fun _ -> "─")) in
  [
    fe_pad width (fe_style ~fg:accent ("╭" ^ rule ^ "╮"));
    fe_pad width
      (fe_style ~fg:accent "│ "
      ^ fe_style ~fg:base ~bold:true "Muse · 个人助理"
      ^ fe_style ~fg:muted
          ("   单一全局对话 · " ^ fe_string "provider" json ^ "/"
         ^ fe_string "model" json));
    fe_pad width
      (fe_style ~fg:accent "│ "
      ^ fe_style ~fg:muted
          "直接说话即可设置：换模型 / 记住这件事 / 设个目标 · /muse-help");
    fe_pad width (fe_style ~fg:accent ("╰" ^ rule ^ "╯"));
    "";
  ]

let render json =
  let width = max 20 (fe_int "width" json) in
  if fe_bool "reset" json then started := false;
  let header = if !started then [] else (started := true; banner ~width json) in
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
  let spinner =
    [| "⠋"; "⠙"; "⠹"; "⠸"; "⠼"; "⠴"; "⠦"; "⠧"; "⠇"; "⠏" |].(
      int_of_float (now *. 10.) mod 10)
  in
  let working =
    if running then
      [ fe_pad width (fe_style ~fg:accent (spinner ^ " Muse 工作中… esc 中断")) ]
    else []
  in
  let memory_panel =
    if !show_memory then
      String.split_on_char '\n' (memory_summary ())
      |> List.filteri (fun i _ -> i < 6)
      |> List.map (fun line ->
             fe_pad width
               (fe_style ~fg:muted ("  " ^ fe_truncate (width - 2) line)))
    else []
  in
  let input = fe_string "input" json in
  let cursor = fe_int "cursor" json in
  let inner = max 10 (width - 4) in
  let flat =
    String.map (fun c -> if c = '\n' || c = '\r' then ' ' else c) input
  in
  let shown, cursor_col =
    if input = "" then ("", 4)
    else if fe_width flat <= inner then (flat, 4 + fe_width (String.sub flat 0 (min (String.length flat) cursor)))
    else
      let tail =
        let chars = fe_codepoints flat in
        let rec drop n = function
          | [] -> []
          | _ :: rest when n > 0 -> drop (n - 1) rest
          | xs -> xs
        in
        drop (max 0 (List.length chars - inner)) chars
        |> List.map snd |> String.concat ""
      in
      (tail, 4 + fe_width tail)
  in
  let composer =
    [
      fe_pad width (fe_style ~fg:accent ("╭" ^ String.concat "" (List.init (max 0 (width - 2)) (fun _ -> "─")) ^ "╮"));
      fe_pad width
        (fe_style ~fg:accent "│ "
        ^ (if input = "" then
             fe_style ~fg:muted "和 Muse 说点什么…（/ 命令，esc 中断）"
           else shown));
      fe_pad width (fe_style ~fg:accent ("╰" ^ String.concat "" (List.init (max 0 (width - 2)) (fun _ -> "─")) ^ "╯"));
    ]
  in
  let notice = fe_string "notice" json in
  let pending = fe_int "pending" json in
  let status =
    String.concat " · "
      ((if fe_bool "exitArmed" json then [ "再按 ctrl+c 退出" ]
        else if notice <> "" then [ notice ]
        else if pending > 0 then [ string_of_int pending ^ " 条排队" ]
        else [])
      @ [
          "muse";
          fe_string "provider" json ^ "/" ^ fe_string "model" json;
          fe_string "agent" json;
          fe_string "tokens" json;
          "ctrl+p 记忆";
          "/opencode 切回";
        ])
  in
  let footer =
    working @ memory_panel @ composer
    @ [ fe_pad width (fe_style ~fg:muted (fe_truncate width status)) ]
  in
  {
    settled;
    live;
    footer;
    cursor_row = List.length working + List.length memory_panel + 1;
    cursor_col;
  }

let () =
  serve_frontend ~name:"muse" ~exit_slashes:[ "opencode" ]
    ~keys:[ "ctrl+p"; "ctrl+t" ] ~render
    ~on_key:(fun key _ ->
      (match key with
       | "ctrl+p" -> show_memory := not !show_memory
       | "ctrl+t" -> show_thinking := not !show_thinking
       | _ -> ());
      "repaint")
