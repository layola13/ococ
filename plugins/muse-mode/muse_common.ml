(* muse-mode shared state + personal-agent layer, shared by the
   server and tui parts. State: {"on":bool,"session":"ses_muse"}
   -- muse has exactly one global conversation. MEMORY.md / USER.md
   summaries are read from $OPENCODE_MUSE_HOME,
   ~/.config/opencode/muse, ~, ~/.config/opencode, then cwd
   (same lookup as the host muse layer). *)

let global_session_id = "ses_muse"

let home_dir () = Option.value (Sys.getenv_opt "HOME") ~default:"."

let state_path () =
  Filename.concat (home_dir ()) ".config/opencode/muse-mode.json"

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

let mkdir_p dir =
  let rec go path =
    if path = "" || path = "." || Sys.file_exists path then ()
    else begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with _ -> ()
    end
  in
  go dir

let write_on on =
  let path = state_path () in
  mkdir_p (Filename.dirname path);
  let oc = open_out path in
  output_string oc
    (Json.to_string
       (Json.Object
          [
            ("on", Json.Bool on);
            ("session", Json.String global_session_id);
          ]));
  close_out oc

let primary_dir () =
  match Sys.getenv_opt "OPENCODE_MUSE_HOME" with
  | Some dir when String.trim dir <> "" -> dir
  | _ -> Filename.concat (home_dir ()) ".config/opencode/muse"

let candidate_dirs () =
  let home = home_dir () in
  [ primary_dir (); home; Filename.concat home ".config/opencode";
    Sys.getcwd () ]

let find_file env_name file_name =
  match Sys.getenv_opt env_name with
  | Some path when String.trim path <> "" ->
      if Sys.file_exists path then Some path else None
  | _ ->
      List.find_map
        (fun dir ->
          let path = Filename.concat dir file_name in
          if Sys.file_exists path then Some path else None)
        (candidate_dirs ())

let summarize text =
  let lines =
    String.split_on_char '\n' text
    |> List.map String.trim
    |> List.filter (fun line ->
           line <> ""
           && not (String.length line >= 4 && String.sub line 0 4 = "<!--"))
  in
  let kept = List.filteri (fun i _ -> i < 60) lines |> String.concat "\n" in
  if String.length kept <= 3000 then kept
  else
    let rec back i =
      if i > 0 && Char.code kept.[i] land 0xC0 = 0x80 then back (i - 1)
      else i
    in
    String.sub kept 0 (back 3000) ^ "\n…（摘要已截断）"

type memory = {
  memory_path : string option;
  user_path : string option;
  memory_summary : string;
  user_summary : string;
}

let load_memory () =
  let load env_name file_name =
    match find_file env_name file_name with
    | Some path -> (
        try
          let ic = open_in_bin path in
          let text = really_input_string ic (in_channel_length ic) in
          close_in ic;
          (Some path, summarize text)
        with _ -> (Some path, ""))
    | None -> (None, "")
  in
  let memory_path, memory_summary = load "OPENCODE_MUSE_MEMORY" "MEMORY.md" in
  let user_path, user_summary = load "OPENCODE_MUSE_USER" "USER.md" in
  { memory_path; user_path; memory_summary; user_summary }

let memory_loaded m = m.memory_path <> None || m.user_path <> None

let memory_text m =
  let section title path summary =
    Printf.sprintf "%s %s\n%s" title
      (Option.value path ~default:"（未找到）")
      (if summary = "" then "（空）" else summary)
  in
  if not (memory_loaded m) then
    Printf.sprintf
      "还没有 MEMORY.md / USER.md。把文件放到 %s/ 下（或 ~/ 下），摘要会注入每轮 muse 对话；也可以 /muse-remember <内容> 创建并写入。"
      (primary_dir ())
  else
    section "USER" m.user_path m.user_summary ^ "\n\n"
    ^ section "MEMORY" m.memory_path m.memory_summary

let remember text =
  let text = String.trim text in
  if text = "" then Error "remember requires non-empty text"
  else
    let path =
      match find_file "OPENCODE_MUSE_MEMORY" "MEMORY.md" with
      | Some path -> path
      | None -> Filename.concat (primary_dir ()) "MEMORY.md"
    in
    try
      mkdir_p (Filename.dirname path);
      let fresh = not (Sys.file_exists path) in
      let oc = open_out_gen [ Open_append; Open_creat; Open_text ] 0o644 path in
      if fresh then output_string oc "# MEMORY\n\n";
      let tm = Unix.localtime (Unix.time ()) in
      Printf.fprintf oc "- [%04d-%02d-%02d] %s\n" (tm.Unix.tm_year + 1900)
        (tm.Unix.tm_mon + 1) tm.Unix.tm_mday text;
      close_out oc;
      Ok path
    with exn -> Error ("cannot write memory: " ^ Printexc.to_string exn)

let status_text () =
  let m = load_memory () in
  Printf.sprintf
    "Muse 状态：%s · 单一全局对话 %s · 记忆 %s（MEMORY %s / USER %s）· /muse-memory 看摘要 · /opencode 回原版"
    (if read_on () then "已开启" else "未开启（/muse-mode 进入）")
    global_session_id
    (if memory_loaded m then "已载入" else "未载入")
    (Option.value m.memory_path ~default:"未找到")
    (Option.value m.user_path ~default:"未找到")

let help_text =
  "Muse 个人助理：只有一个全局对话，直接对话改设置。/muse-mode 进入 · /muse-status 状态 · /muse-memory 记忆摘要 · /muse-remember <内容> 记入 MEMORY · /muse-help 本帮助 · /opencode 回原版 TUI。原版 slash 命令照常可用。"

(* Personal-assistant instruction layer with MEMORY/USER summaries
   injected; appended by the server context hook while muse is on. *)
let instructions () =
  let m = load_memory () in
  let memory_section =
    let parts =
      (if m.user_summary <> "" then
         [ "About the user (USER.md summary):\n" ^ m.user_summary ]
       else [])
      @
      if m.memory_summary <> "" then
        [ "Long-term memory (MEMORY.md summary):\n" ^ m.memory_summary ]
      else []
    in
    match parts with
    | [] ->
        "No MEMORY.md / USER.md was found yet; save durable preferences with muse_remember."
    | _ -> String.concat "\n\n" parts
  in
  "You are Muse, the user's personal agent. There is exactly one \
   global conversation; everything the user asks lives in it. \
   Settings are changed by dialogue: when the user asks to change \
   model, agent, directory or other settings, call the settings \
   tools instead of telling them to open a picker. For multi-step \
   work, state a short plan first, show progress as you go, and \
   finish with the result. Track durable goals and commitments \
   the user mentions. When the user asks you to remember \
   something or states a durable preference, save it with \
   muse_remember; check muse_memory before answering about the \
   user or past decisions. Explain errors in plain language: what \
   happened, why, and what to do next. Reply in the user's \
   language.\n\n"
  ^ memory_section
