(* muse-mode host layer: the personal-agent frontend is a real
   mode, not mini with a label. One single global conversation
   ([global_session_id], resumed on every entry, archived in place
   on clear), a muse header/status surface, dialogue settings
   tools (the ocmini settings tools plus the muse_* tools below),
   a personal-assistant instruction layer, and MEMORY.md / USER.md
   summaries injected into every muse turn.

   Memory files are looked up, per file, in order:
   $OPENCODE_MUSE_MEMORY / $OPENCODE_MUSE_USER (explicit file),
   $OPENCODE_MUSE_HOME, ~/.config/opencode/muse, ~,
   ~/.config/opencode, then the working directory. [remember]
   appends to the MEMORY.md that was found, or creates
   ~/.config/opencode/muse/MEMORY.md. *)

let global_session_id = "ses_muse"

type memory = {
  memory_path : string option;
  user_path : string option;
  memory_summary : string;
  user_summary : string;
}

let empty_memory =
  { memory_path = None; user_path = None; memory_summary = "";
    user_summary = "" }

let home_dir () = Option.value (Sys.getenv_opt "HOME") ~default:"."

let primary_dir () =
  match Sys.getenv_opt "OPENCODE_MUSE_HOME" with
  | Some dir when String.trim dir <> "" -> dir
  | _ ->
      Filename.concat (home_dir ()) ".config/opencode/muse"

let candidate_dirs () =
  let home = home_dir () in
  let dirs =
    [
      primary_dir ();
      home;
      Filename.concat home ".config/opencode";
      Sys.getcwd ();
    ]
  in
  List.fold_left
    (fun kept dir -> if List.mem dir kept then kept else kept @ [ dir ])
    [] dirs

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

let read_file path =
  try
    let ic = open_in_bin path in
    let text = really_input_string ic (in_channel_length ic) in
    close_in ic;
    Some text
  with _ -> None

(* Byte cap that never splits a UTF-8 sequence. *)
let truncate_bytes cap text =
  if String.length text <= cap then text
  else
    let rec back i =
      if i > 0 && Char.code text.[i] land 0xC0 = 0x80 then back (i - 1)
      else i
    in
    String.sub text 0 (back cap)

(* Summary = the meaningful lines (headings, bullets, prose),
   capped so a huge MEMORY.md cannot blow up every request. *)
let summarize ?(max_lines = 60) ?(max_chars = 3000) text =
  let lines =
    String.split_on_char '\n' text
    |> List.map String.trim
    |> List.filter (fun line ->
           line <> ""
           && not
                (String.length line >= 4
                && String.sub line 0 4 = "<!--"))
  in
  let kept, dropped =
    if List.length lines <= max_lines then (lines, 0)
    else
      ( List.filteri (fun i _ -> i < max_lines) lines,
        List.length lines - max_lines )
  in
  let body = String.concat "\n" kept in
  let body, cut =
    if String.length body <= max_chars then (body, false)
    else (truncate_bytes max_chars body, true)
  in
  if dropped > 0 || cut then
    body
    ^ Printf.sprintf "\n…（摘要已截断，原文共 %d 行）"
        (List.length lines)
  else body

let load_memory () =
  let load env_name file_name =
    match find_file env_name file_name with
    | Some path -> (
        match read_file path with
        | Some text -> (Some path, summarize text)
        | None -> (Some path, ""))
    | None -> (None, "")
  in
  let memory_path, memory_summary =
    load "OPENCODE_MUSE_MEMORY" "MEMORY.md"
  in
  let user_path, user_summary = load "OPENCODE_MUSE_USER" "USER.md" in
  { memory_path; user_path; memory_summary; user_summary }

let memory_loaded memory =
  memory.memory_path <> None || memory.user_path <> None

let mkdir_p dir =
  let rec go path =
    if path = "" || path = "." || Sys.file_exists path then ()
    else begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with _ -> ()
    end
  in
  go dir

(* Append one durable note to MEMORY.md (the file that was found,
   else the primary muse dir). Returns the path written. *)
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
      let oc =
        open_out_gen [ Open_append; Open_creat; Open_text ] 0o644 path
      in
      if fresh then output_string oc "# MEMORY\n\n";
      let tm = Unix.localtime (Unix.time ()) in
      Printf.fprintf oc "- [%04d-%02d-%02d] %s\n" (tm.Unix.tm_year + 1900)
        (tm.Unix.tm_mon + 1) tm.Unix.tm_mday text;
      close_out oc;
      Ok path
    with exn -> Error ("cannot write memory: " ^ Printexc.to_string exn)

(* --- instruction layer (appended to muse turns only) --- *)

let instruction memory =
  let memory_section =
    let parts =
      (if memory.user_summary <> "" then
         [ "About the user (USER.md summary):\n" ^ memory.user_summary ]
       else [])
      @
      if memory.memory_summary <> "" then
        [ "Long-term memory (MEMORY.md summary):\n"
          ^ memory.memory_summary ]
      else []
    in
    match parts with
    | [] ->
        "No MEMORY.md / USER.md was found yet; when the user shares \
         a durable preference or fact, save it with muse_remember."
    | _ -> String.concat "\n\n" parts
  in
  "You are Muse, the user's personal agent, running in muse mode. \
   There is exactly one global conversation: everything the user \
   asks lives in it, across directories and restarts; there is no \
   session list and no switching conversations. Settings are \
   changed by dialogue, not by pickers: when the user asks (in any \
   language) to change model, agent, variant/thinking effort, \
   working directory, display options, goal, or to clear/compact \
   the conversation or see status, call the matching settings tool \
   (switch_model, list_models, switch_agent, list_agents, \
   set_variant, change_directory, new_session, compact, status, \
   set_thinking, set_tools, goal, muse_status, muse_settings, \
   muse_memory, muse_remember, muse_goals) and only confirm after \
   the tool result returns. Never invent model or agent ids; call \
   list_models/list_agents when unsure. Switching a git branch is \
   not switching a model. For multi-step work, state a short plan \
   first, show progress as you go, and finish with the result and \
   what remains. Track durable goals and commitments the user \
   mentions (goal / muse_goals) and check them when relevant. \
   When the user asks you to remember something, or states a \
   durable preference, fact, or decision, save it with \
   muse_remember; use muse_memory to re-read the stored summaries \
   before answering questions about the user or past decisions. \
   Explain errors in plain language: what happened, why, and what \
   to do next. Reply in the user's language, keep routine replies \
   short, and do the work instead of describing how it could be \
   done.\n\n"
  ^ memory_section

(* --- dialogue tools (muse turns only, on top of the ocmini
   settings tools) --- *)

let definitions =
  [
    Ocmini_tools.tool ~name:"muse_status"
      ~description:
        "Report muse mode status: the single global conversation, \
         model, agent, variant, working directory, message count, \
         goal, and whether MEMORY.md / USER.md summaries are \
         loaded. Call when the user asks about current status/state."
      [] [];
    Ocmini_tools.tool ~name:"muse_settings"
      ~description:
        "Report the current muse settings (model, agent, variant, \
         directory, thinking/tool display, memory files). Call when \
         the user asks to see settings; change them with the \
         switch_*/set_* settings tools."
      [] [];
    Ocmini_tools.tool ~name:"muse_memory"
      ~description:
        "Re-read the MEMORY.md / USER.md summaries and their file \
         paths. Call before answering questions about the user, \
         their preferences, or past decisions, or when the user \
         asks what you remember."
      [] [];
    Ocmini_tools.tool ~name:"muse_remember"
      ~description:
        "Save one durable note (preference, fact, decision, \
         commitment) to MEMORY.md so future muse turns see it. Call \
         when the user asks you to remember something or states a \
         durable preference/fact. Keep the note short and factual; \
         never save credentials or secrets."
      [ ("text", "string", "The note to remember") ] [ "text" ];
    Ocmini_tools.tool ~name:"muse_goals"
      ~description:
        "Manage the muse goal/commitment for this global \
         conversation: action is one of view, set, pause, resume, \
         clear. For set, pass the objective text."
      [
        ("action", "string", "view | set | pause | resume | clear");
        ("objective", "string", "Goal objective (only for action=set)");
      ]
      [ "action" ];
  ]

let names =
  List.map (fun (t : Provider_openai.tool) -> t.name) definitions

(* --- header / status / help text --- *)

let header_text ~provider ~model ~agent ~directory ~messages memory =
  Printf.sprintf
    "Muse · 个人助理 · 单一全局对话\n\
     模型 %s/%s · agent %s · 目录 %s · 消息 %d 条\n\
     记忆 %s · 直接对话改设置 · /muse-help 看命令 · /opencode 回原版"
    provider model agent directory messages
    (if memory_loaded memory then "MEMORY/USER 已载入"
     else "未找到 MEMORY/USER（/muse-memory 看路径）")

let status_text ~provider ~model ~variant ~agent ~directory ~session_id
    ~messages ~goal memory =
  Printf.sprintf
    "Muse 状态\n\
     前端 muse（个人助理）· 单一全局对话 %s\n\
     模型 %s/%s%s · agent %s\n\
     目录 %s · 消息 %d 条\n\
     目标 %s\n\
     MEMORY %s\n\
     USER %s"
    session_id provider model
    (match variant with Some v -> "#" ^ v | None -> "")
    agent directory messages
    (match goal with Some text -> text | None -> "（未设置）")
    (Option.value memory.memory_path ~default:"（未找到）")
    (Option.value memory.user_path ~default:"（未找到）")

let memory_text memory =
  let section title path summary =
    Printf.sprintf "%s %s\n%s" title
      (Option.value path ~default:"（未找到）")
      (if summary = "" then "（空）" else summary)
  in
  if not (memory_loaded memory) then
    Printf.sprintf
      "还没有 MEMORY.md / USER.md。把文件放到 %s/ 下（或 ~/ 下），\
       摘要会注入每轮 muse 对话；也可以直接说「记住 …」或 \
       /muse-remember <内容>，我会创建并写入。"
      (primary_dir ())
  else
    section "USER" memory.user_path memory.user_summary
    ^ "\n\n"
    ^ section "MEMORY" memory.memory_path memory.memory_summary

let help_text =
  "Muse 个人助理：只有一个全局对话，直接对话就能办事和改设置。\n\
   对话示例：切换到 <模型>模型 · 有哪些模型 · 记住 <偏好> · \
   你记得什么 · 设置目标 <目标> · 清空重开 · 当前状态\n\
   muse 命令（本地执行）：\n\
   /muse-status 状态 · /muse-memory 记忆摘要 · \
   /muse-remember <内容> 记入 MEMORY\n\
   /muse-goals 目标 · /muse-settings 设置 · /muse-help 本帮助\n\
   /muse-model <模型> · /muse-agent <agent> · /muse-cd <路径> · \
   /muse-clear 清空重开（归档旧对话）\n\
   原版 slash 命令照常可用（/model /compact /goal /diff …）；\n\
   /mini-mode 进 mini 前端，/opencode 回原版 TUI（同一全局对话）。"
