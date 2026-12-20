(* ocmini slash commands: exact local commands only. Natural
   language is never pattern-matched here -- it goes to the model,
   which changes settings through the ocmini settings tools
   (Ocmini_tools). Pure and unit-tested; the frontend executes
   slash actions against the shared core API. *)

type command =
  | Prompt of string
  | Switch_model of string (* raw query, fuzzy-matched by caller *)
  | Switch_dir of string
  | Switch_agent of string
  | Switch_variant of string
  | List_models
  | List_agents
  | Set_thinking of bool
  | Set_tools of bool
  | New_session
  | Compact
  | Status
  | Help
  | Exit
  (* simplified waterfall mappings of the TUI dialogs/panels:
     same core API, text presentation + dialogue/slash input *)
  | Goal_set of string
  | Goal_view
  | Goal_pause
  | Goal_resume
  | Goal_clear
  | Rename_session of string
  | Undo
  | Redo
  | Copy_last
  | Export_session
  | Timeline
  | Find_in_session of string
  | Usage
  | List_mcps
  | List_plugins
  | List_skills
  | List_themes
  | Switch_theme of string
  | Connect of string option
  | Diff
  | Todo
  | Jobs
  | Subagents
  | Worktrees
  | Settings
  | Editor
  | Clear_screen
  | Reload_config
  | Debug_info
  | Btw of string
  | Mode_switch of string (* "mini" | "muse" | "opencode" *)
  (* muse-mode commands: personal-agent surface, local execution *)
  | Muse_status
  | Muse_memory
  | Muse_remember of string
  | Muse_goals
  | Muse_settings
  | Muse_help
  | Muse_clear

let trim = String.trim

let lower_ascii s = String.lowercase_ascii s

let starts_with s prefix =
  let n = String.length prefix in
  String.length s >= n && String.sub s 0 n = prefix

let ends_with s suffix =
  let n = String.length suffix in
  String.length s >= n && String.sub s (String.length s - n) n = suffix

let strip_prefix s prefix =
  trim (String.sub s (String.length prefix) (String.length s - String.length prefix))

let strip_suffix s suffix =
  trim (String.sub s 0 (String.length s - String.length suffix))

(* Trailing sentence punctuation from dictation/typing. *)
let strip_punct s =
  let s = trim s in
  let rec go s =
    if s = "" then s
    else
      let last = s.[String.length s - 1] in
      if last = '.' || last = '!' || last = '?' then
        go (trim (String.sub s 0 (String.length s - 1)))
      else if ends_with s "。" || ends_with s "！" || ends_with s "？" then
        go (trim (String.sub s 0 (String.length s - 3)))
      else s
  in
  go s

let mem x xs = List.mem x xs

(* Slash commands only: exact, local, no model round-trip.
   Natural-language settings are NOT matched here anymore -- every
   non-slash input is a prompt, and the model decides via the
   ocmini settings tools (Ocmini_tools). Regex matching misfired
   (e.g. switching a git branch read as switching a model). *)
let parse input =
  let raw = trim input in
  if not (starts_with raw "/") then Prompt raw
  else
    let text = strip_punct raw in
    let low = lower_ascii text in
    let arg prefix =
      if starts_with low prefix then
        let value = strip_prefix text prefix in
        if value = "" then None else Some value
      else None
    in
    if mem low [ "/exit"; "/quit"; "/q" ] then Exit
    else if low = "/opencode" then Mode_switch "opencode"
    else if mem low [ "/mini-mode"; "/mini" ] then Mode_switch "mini"
    else if mem low [ "/muse-mode"; "/muse" ] then Mode_switch "muse"
    else if low = "/muse-status" then Muse_status
    else if low = "/muse-memory" then Muse_memory
    else if low = "/muse-goals" then Muse_goals
    else if low = "/muse-settings" then Muse_settings
    else if mem low [ "/muse-help"; "/muse-commands" ] then Muse_help
    else if mem low [ "/muse-clear"; "/muse-new" ] then Muse_clear
    else if low = "/help" then Help
    else if low = "/new" then New_session
    else if low = "/compact" then Compact
    else if low = "/status" then Status
    else if mem low [ "/models"; "/model" ] then List_models
    else if mem low [ "/agents"; "/agent" ] then List_agents
    else if mem low [ "/thinking on"; "/thinking show" ] then
      Set_thinking true
    else if mem low [ "/thinking off"; "/thinking hide" ] then
      Set_thinking false
    else if mem low [ "/tools on"; "/tools show" ] then Set_tools true
    else if mem low [ "/tools off"; "/tools hide" ] then Set_tools false
    else if mem low [ "/goal"; "/goal view" ] then Goal_view
    else if low = "/goal pause" then Goal_pause
    else if low = "/goal resume" then Goal_resume
    else if low = "/goal clear" then Goal_clear
    else if low = "/undo" then Undo
    else if low = "/redo" then Redo
    else if low = "/copy" then Copy_last
    else if low = "/export" then Export_session
    else if low = "/timeline" then Timeline
    else if mem low [ "/usage"; "/stats" ] then Usage
    else if low = "/mcps" then List_mcps
    else if low = "/plugins" then List_plugins
    else if low = "/skills" then List_skills
    else if mem low [ "/themes"; "/theme" ] then List_themes
    else if mem low [ "/connect"; "/login"; "/auth" ] then Connect None
    else if low = "/diff" then Diff
    else if low = "/todo" then Todo
    else if low = "/jobs" then Jobs
    else if low = "/subagents" then Subagents
    else if low = "/worktrees" then Worktrees
    else if low = "/settings" then Settings
    else if low = "/editor" then Editor
    else if low = "/clear" then Clear_screen
    else if low = "/reload" then Reload_config
    else if low = "/debug" then Debug_info
    else
      match arg "/muse-remember " with
      | Some text -> Muse_remember text
      | None -> (
          match arg "/muse-model " with
          | Some name -> Switch_model name
          | None -> (
              match arg "/muse-agent " with
              | Some name -> Switch_agent name
              | None -> (
                  match arg "/muse-cd " with
                  | Some path -> Switch_dir path
                  | None -> (
      match arg "/goal " with
      | Some objective -> Goal_set objective
      | None -> (
                  match arg "/rename " with
                  | Some title -> Rename_session title
                  | None -> (
                      match arg "/find " with
                      | Some query -> Find_in_session query
                      | None -> (
                          match arg "/themes " with
                          | Some name -> Switch_theme name
                          | None -> (
                              match arg "/theme " with
                              | Some name -> Switch_theme name
                              | None -> (
                                  match arg "/connect " with
                                  | Some target ->
                                      Connect (Some target)
                                  | None -> (
                                      match arg "/btw " with
                                      | Some question -> Btw question
                                      | None -> (
                                          match arg "/cd " with
                                          | Some path -> Switch_dir path
                                          | None -> (
                                              match arg "/agent " with
                                              | Some name ->
                                                  Switch_agent name
                                              | None -> (
                                                  match
                                                    arg "/variant "
                                                  with
                                                  | Some name ->
                                                      Switch_variant name
                                                  | None -> (
                                                      match
                                                        arg "/model "
                                                      with
                                                      | Some name ->
                                                          Switch_model
                                                            name
                                                      | None ->
                                                          Prompt raw))))))))))))))

(* --- fuzzy model matching over the catalog --- *)

type candidate = { provider_id : string; model_id : string; name : string }

let normalize s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      let c = Char.lowercase_ascii c in
      if
        (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
      then Buffer.add_char buf c)
    s;
  Buffer.contents buf

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  if m = 0 then true
  else if m > n then false
  else
    let rec go i =
      if i + m > n then false
      else if String.sub hay i m = needle then true
      else go (i + 1)
    in
    go 0

(* Score: exact > prefix > substring > subsequence; ties prefer the
   opencode (free) provider, then the shorter model id. *)
let match_model ?current_provider query candidates =
  let q = normalize query in
  if q = "" then None
  else
    let score (c : candidate) =
      let base =
      let id = normalize c.model_id in
      let name = normalize c.name in
      let full = normalize (c.provider_id ^ c.model_id) in
      if q = id || q = name || q = full then 100
      else if starts_with id q || starts_with name q then 80
      else if contains id q || contains name q || contains full q then 60
      else
        (* subsequence *)
        let rec sub i j =
          if j >= String.length q then true
          else if i >= String.length id then false
          else if id.[i] = q.[j] then sub (i + 1) (j + 1)
          else sub (i + 1) j
        in
        if sub 0 0 then 30 else 0
      in
      (* free opencode models are the default surface: a strong
         bonus so "ember" lands on muse-ember-1.1-free, not a
         same-named paid model on another provider *)
      if base = 0 then 0
      else
        base
        + (if Some c.provider_id = current_provider then 30 else 0)
        + (if c.provider_id = "opencode" then 25 else 0)
    in
    let ranked =
      List.filter_map
        (fun c ->
          let s = score c in
          if s = 0 then None else Some (s, c))
        candidates
    in
    match
      List.sort
        (fun (s1, a) (s2, b) ->
          if s1 <> s2 then compare s2 s1
          else
            let free c = if c.provider_id = "opencode" then 0 else 1 in
            let f = compare (free a) (free b) in
            if f <> 0 then f
            else compare (String.length a.model_id) (String.length b.model_id))
        ranked
    with
    | [] -> None
    | (_, c) :: _ -> Some c

let help_text =
  "直接对话就能改设置（模型会调用设置工具执行）：\n\
   · 切换到 <模型>模型 / 有哪些模型 — 换模型/列模型（实时 catalog）\n\
   · 切换到 <agent> agent / 有哪些agent — 换 agent\n\
   · 思考强度 high — variant；工作目录切换到 <路径> — 换目录\n\
   · 清空重开（旧对话归档，仍是同一个对话）/ 压缩上下文 / 当前状态 / 设置目标 <目标>\n\
   · 显示思考 / 隐藏工具；ocmini 永远只有一个对话，启动自动续上\n\
   esc：忙时中断当前轮；question/permission 出现时取消；闲时清空输入。\n\
   question/permission 出现时直接打字选择：↑↓ 选、Enter 确认、Esc 取消，\n\
   也可以输入选项序号。\n\
   slash 命令同样可用（精确、本地执行，与对话共用同一核心 API）：\n\
   /model <模型> /agent <agent> /variant <等级> /cd <路径> /new /compact\n\
   /status /models /agents /thinking on|off /tools on|off /goal <目标>\n\
   /rename <标题> /undo /redo /copy /export /timeline\n\
   /find <文本> /usage /mcps /plugins /skills /themes /connect /diff\n\
   /todo /settings /editor /clear /reload /debug /btw <问题> /help /q\n   /mini-mode /muse-mode /opencode — 切换前端（同一全局对话）\n\
   muse: /muse-status /muse-memory /muse-remember <内容> /muse-goals\n\
   /muse-settings /muse-help /muse-model <模型> /muse-clear"
