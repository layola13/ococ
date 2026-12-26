(* priten-rule plugin (user 2026-12-26): avoid the pirten
   single-session 100-call cap. Command spelling is the
   user's: /priten-rule on|off|status (not pirten), blue P
   info-bar indicator while on.

   How it works, no manual step in the normal path:
   - server hooks count model steps (session
     experimental.step, one per model call) and tool calls
     (tool execute.after) per session, persisted.
   - At the threshold (default 78, configurable 10..95) the
     step hook injects one synthetic instruction: finish the
     smallest in-flight change, write HANDOFF.md with the
     official five sections, then stop. Prompt shape: this
     is a synthetic message in-session, the system prompt
     and tool descriptions are never rewritten.
   - When a tool call writes HANDOFF.md after that, the
     plugin spawns a fresh top-level session with first
     prompt "阅读 HANDOFF.md 继续执行" and switches the TUI
     to it (tui.session.select) with a toast.
   - Hard cap (threshold+12, max 95): if the model never
     wrote HANDOFF.md, the plugin writes a skeleton
     HANDOFF.md itself (known facts only, gaps marked) and
     spawns/selects the new session, still before 100.
   - AGENTS.md generation lives in the same command/panel:
     fetch https://free.pirten.com/handoff/AGENTS.md,
     builtin copy as fallback (labelled), append to an
     existing project-root AGENTS.md behind a dedupe
     marker, create it when absent.

   The hook events carry no model field, so the on/off
   switch is the gate: install + on = pirten sessions.
   Default ON (installing this plugin is the opt-in);
   /priten-rule off = zero impact, no tools registered
   either way. *)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let starts_with prefix s =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let fields_of = function Json.Object fields -> fields | _ -> []
let get name json = List.assoc_opt name (fields_of json)

let get_string name json =
  match get name json with Some (Json.String s) -> Some s | _ -> None

let get_bool name json =
  match get name json with Some (Json.Bool b) -> Some b | _ -> None

let get_int name json =
  match get name json with
  | Some (Json.Number n) -> int_of_string_opt n
  | _ -> None

let mkdir_p dir =
  let rec go path =
    if
      path <> "" && path <> "/" && path <> "."
      && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

let read_file path =
  try
    let ic = open_in_bin path in
    let text =
      Fun.protect
        ~finally:(fun () -> close_in_noerr ic)
        (fun () ->
          let buf = Buffer.create 4096 in
          (try
             while true do
               Buffer.add_channel buf ic 8192
             done
           with End_of_file -> ());
          Buffer.contents buf)
    in
    Some text
  with _ -> None

let write_file_atomic path text =
  try
    mkdir_p (Filename.dirname path);
    let tmp, oc =
      Filename.open_temp_file ~mode:[ Open_wronly ]
        ~temp_dir:(Filename.dirname path) ".priten-" ".tmp"
    in
    Fun.protect
      ~finally:(fun () ->
        (try close_out oc with Sys_error _ -> ());
        try Sys.remove tmp with Sys_error _ -> ())
      (fun () ->
        output_string oc text;
        close_out oc;
        Unix.rename tmp path);
    Ok ()
  with
  | Sys_error message -> Error (path ^ ": " ^ message)
  | Unix.Unix_error (err, _, _) ->
      Error (path ^ ": " ^ Unix.error_message err)

(* ---------- config ---------- *)

type config = {
  enabled : bool;
  threshold : int;
  auto_spawn : bool;
  model : string option;
}

let default_config =
  { enabled = true; threshold = 78; auto_spawn = true; model = None }

let clamp_threshold n = max 10 (min 95 n)
let hard_cap cfg = min 95 (cfg.threshold + 12)

let config_dir () =
  match Sys.getenv_opt "OPENCODE_CONFIG_DIR" with
  | Some dir when dir <> "" -> dir
  | _ -> (
      match Sys.getenv_opt "XDG_CONFIG_HOME" with
      | Some dir when dir <> "" -> Filename.concat dir "opencode"
      | _ -> (
          match Sys.getenv_opt "HOME" with
          | Some home ->
              Filename.concat (Filename.concat home ".config") "opencode"
          | None -> ".config/opencode"))

let config_path () =
  match Sys.getenv_opt "PRITEN_RULE_CONFIG" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "priten-rule.json"

let state_path () =
  match Sys.getenv_opt "PRITEN_RULE_STATE" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "priten-rule-state.json"

let config_of_json json =
  {
    enabled =
      Option.value (get_bool "enabled" json) ~default:true;
    threshold =
      clamp_threshold
        (Option.value (get_int "threshold" json) ~default:78);
    auto_spawn =
      Option.value (get_bool "autoSpawn" json) ~default:true;
    model =
      (match get_string "model" json with
       | Some m when String.trim m <> "" -> Some (String.trim m)
       | _ -> None);
  }

let json_of_config cfg =
  Json.Object
    ([
       ("enabled", Json.Bool cfg.enabled);
       ("threshold", Json.Number (string_of_int cfg.threshold));
       ("autoSpawn", Json.Bool cfg.auto_spawn);
     ]
    @
    match cfg.model with
    | Some model -> [ ("model", Json.String model) ]
    | None -> [])

let load_config () =
  match read_file (config_path ()) with
  | Some text -> (
      match Json.parse text with
      | Ok (Json.Object _ as json) -> config_of_json json
      | _ -> default_config)
  | None -> default_config

let save_config cfg =
  match
    write_file_atomic (config_path ())
      (Json.to_string_pretty (json_of_config cfg) ^ "\n")
  with
  | Ok () -> Ok ()
  | Error message -> Error ("priten-rule: cannot save config " ^ message)

let cache : (string * int * float * config) option ref = ref None

let load_config_cached () =
  let path = config_path () in
  let stamp =
    try
      let stat = Unix.stat path in
      (stat.Unix.st_size, stat.Unix.st_mtime)
    with _ -> (-1, 0.0)
  in
  match !cache with
  | Some (cached_path, size, mtime, cfg)
    when cached_path = path && (size, mtime) = stamp ->
      cfg
  | _ ->
      let cfg = load_config () in
      cache := Some (path, fst stamp, snd stamp, cfg);
      cfg

(* Model for the spawned session: explicit config wins,
   else opencode.json "model" when present, else host
   default. Hook events carry no model, so this is the
   honest best available; status shows which applies. *)
let spawn_model cfg =
  match cfg.model with
  | Some _ as model -> model
  | None -> (
      match
        read_file (Filename.concat (config_dir ()) "opencode.json")
      with
      | Some text -> (
          match Json.parse text with
          | Ok json -> get_string "model" json
          | Error _ -> None)
      | None -> None)

(* ---------- per-session counts ---------- *)

type session_state = {
  session_id : string;
  steps : int;
  tools : int;
  requested : bool;
  spawned : bool;
  updated : float;
}

let empty_session session_id =
  {
    session_id;
    steps = 0;
    tools = 0;
    requested = false;
    spawned = false;
    updated = Unix.gettimeofday ();
  }

let state_mutex = Mutex.create ()

let load_state () =
  match read_file (state_path ()) with
  | Some text -> (
      match Json.parse text with
      | Ok json -> (
          match get "sessions" json with
          | Some (Json.Array items) ->
              List.filter_map
                (fun item ->
                  match get_string "sessionID" item with
                  | None -> None
                  | Some session_id ->
                      Some
                        {
                          session_id;
                          steps =
                            Option.value (get_int "steps" item)
                              ~default:0;
                          tools =
                            Option.value (get_int "tools" item)
                              ~default:0;
                          requested =
                            Option.value
                              (get_bool "requested" item)
                              ~default:false;
                          spawned =
                            Option.value (get_bool "spawned" item)
                              ~default:false;
                          updated =
                            (match get "updated" item with
                             | Some (Json.Number n) ->
                                 Option.value (float_of_string_opt n)
                                   ~default:0.0
                             | _ -> 0.0);
                        })
                items
          | _ -> [])
      | Error _ -> [])
  | None -> []

let save_state sessions =
  (* keep the 50 most recently updated *)
  let sessions =
    List.sort
      (fun a b -> compare b.updated a.updated)
      sessions
    |> List.filteri (fun i _ -> i < 50)
  in
  let json =
    Json.Object
      [
        ( "sessions",
          Json.Array
            (List.map
               (fun s ->
                 Json.Object
                   [
                     ("sessionID", Json.String s.session_id);
                     ("steps", Json.Number (string_of_int s.steps));
                     ("tools", Json.Number (string_of_int s.tools));
                     ("requested", Json.Bool s.requested);
                     ("spawned", Json.Bool s.spawned);
                     ( "updated",
                       Json.Number (Printf.sprintf "%.0f" s.updated)
                     );
                   ])
               sessions) );
      ]
  in
  ignore
    (write_file_atomic (state_path ())
       (Json.to_string_pretty json ^ "\n"))

(* Update one session under lock; returns the new record. *)
let update_session session_id f =
  Mutex.lock state_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock state_mutex)
    (fun () ->
      let sessions = load_state () in
      let current =
        match
          List.find_opt (fun s -> s.session_id = session_id) sessions
        with
        | Some s -> s
        | None -> empty_session session_id
      in
      let next = { (f current) with updated = Unix.gettimeofday () } in
      let rest =
        List.filter (fun s -> s.session_id <> session_id) sessions
      in
      save_state (next :: rest);
      next)

let peek_session session_id =
  List.find_opt (fun s -> s.session_id = session_id) (load_state ())

let latest_session () =
  match
    List.sort (fun a b -> compare b.updated a.updated) (load_state ())
  with
  | s :: _ -> Some s
  | [] -> None

(* ---------- project root / HANDOFF / AGENTS ---------- *)

let run_capture argv =
  try
    let ic =
      Unix.open_process_args_in argv.(0) argv
    in
    let text =
      Fun.protect
        ~finally:(fun () -> ignore (Unix.close_process_in ic))
        (fun () ->
          let buf = Buffer.create 1024 in
          (try
             while true do
               Buffer.add_channel buf ic 4096
             done
           with End_of_file -> ());
          Buffer.contents buf)
    in
    Some (String.trim text)
  with _ -> None

let project_root () =
  match Sys.getenv_opt "PRITEN_RULE_ROOT" with
  | Some dir when dir <> "" -> dir
  | _ -> (
      match
        run_capture [| "git"; "rev-parse"; "--show-toplevel" |]
      with
      | Some root when root <> "" && Sys.file_exists root -> root
      | _ -> Sys.getcwd ())

let handoff_path () = Filename.concat (project_root ()) "HANDOFF.md"
let agents_path () = Filename.concat (project_root ()) "AGENTS.md"

let agents_url = "https://free.pirten.com/handoff/AGENTS.md"
let agents_marker = "<!-- priten-rule:agents -->"

(* Builtin copy of the official file (fetched 2026-12-26),
   used only when the fetch fails, and labelled as such. *)
let builtin_agents =
  {|# Pirten 会话自动交接规则（Codex CLI / AGENTS.md）

## 78~80 轮自动交接硬规则

为避免触发单会话 100 次调用上限或 250K 输入上下文上限（本站不启用上下文压缩），请在长任务中严格执行以下交接流程：

1. **主动计数与预警**：
   - 在连续开发与工具调用过程中，持续关注当前会话累计工具/助手轮次与上下文体积。
   - 正常阶段专注于端到端代码修改、命令验证与排查，无需提前打断任务。

2. **触发交接时机（满足任一条件即执行）**：
   - 当前会话助手/工具轮次达到 **78~80 轮**；
   - 或自估当前上下文输入已接近 **180K~200K tokens**（长日志、大文件较多时提前触发）。

3. **交接动作（写入 `HANDOFF.md` 后停下）**：
   - 立刻将当前进行中的最小改动收尾到可编译/可定位状态，不要在临近上限时开启新的大重构。
   - 在项目根目录创建或覆盖写入 `HANDOFF.md`，必须包含以下 5 节：
     1. **当前总目标与验收标准**（一句话说明最终要做成什么、怎么算通过）
     2. **已完成改动清单**（精确列出改过的文件路径、关键函数/符号与改动要点）
     3. **已运行验证与真实结果**（命令、通过项、当前仍存在的失败点与原样报错摘要）
     4. **未完成事项与下一步第一条指令**（按顺序写明新会话接手后立刻要做的 1~3 步）
     5. **关键约束与已排雷结论**（明确不能碰的边界、已经试过但行不通的方案）
   - 写完 `HANDOFF.md` 后，在回复中明确提醒用户：
     > 「当前会话已接近 80 轮安全交接点，我已把完整进度、文件清单与下一步指令写入 `HANDOFF.md`。请新开一个会话，首句直接发送：`阅读 HANDOFF.md 继续执行`，即可无缝续接。」

4. **新会话接手规则**：
   - 当用户要求阅读 `HANDOFF.md` 继续时，先完整读取 `HANDOFF.md` 与其中提到的关键文件，再从「下一步第一条指令」继续推进，不要重复做已完成的改动。
   - 全部任务验收完成后，可按需更新或清理 `HANDOFF.md`。
|}

let fetch_agents () =
  let attempts =
    [
      [| "curl"; "-fsSL"; "--max-time"; "10"; agents_url |];
      [| "wget"; "-qO-"; "--timeout=10"; agents_url |];
    ]
  in
  let rec go = function
    | [] -> None
    | argv :: rest -> (
        match run_capture argv with
        | Some text
          when String.length text > 200
               && String.length text < 65536
               && contains text "HANDOFF.md" ->
            Some text
        | _ -> go rest)
  in
  go attempts

(* Returns (message lines, source) or Error. [fetch] is
   injectable for tests; production passes [fetch_agents]. *)
let generate_agents ?(fetch = fetch_agents) () =
  let path = agents_path () in
  let existing = read_file path in
  match existing with
  | Some text
    when contains text agents_marker
         || contains text "Pirten 会话自动交接规则" ->
      Ok
        ( [
            "priten-rule: AGENTS.md already contains the pirten \
             handoff rules, not appended again: " ^ path;
          ],
          "existing" )
  | _ ->
      let content, source =
        match fetch () with
        | Some text -> (text, "fetched " ^ agents_url)
        | None ->
            ( builtin_agents,
              "builtin copy (fetch failed: " ^ agents_url ^ ")" )
      in
      let block = agents_marker ^ "\n" ^ String.trim content ^ "\n" in
      let text, action =
        match existing with
        | Some old ->
            ( String.trim old ^ "\n\n" ^ block,
              "appended to existing AGENTS.md" )
        | None -> (block, "created AGENTS.md")
      in
      (match write_file_atomic path text with
       | Ok () ->
           Ok
             ( [
                 "priten-rule: " ^ action ^ ": " ^ path;
                 "source: " ^ source;
               ],
               source )
       | Error message -> Error ("priten-rule: " ^ message))

let handoff_instruction cfg state =
  Printf.sprintf
    "[priten-rule] 当前会话已达 %d 轮（阈值 %d，单会话上限 100）。\
     立刻执行交接，不要开启新工作：1) 把进行中的最小改动收尾到可编译/\
     可定位状态；2) 在项目根目录 %s 覆盖写入 HANDOFF.md，必须含五节：\
     当前总目标与验收标准 / 已完成改动清单（文件路径与关键符号）/ \
     已运行验证与真实结果 / 未完成事项与下一步第一条指令 / \
     关键约束与已排雷结论；3) 写完后只回复交接提醒并停下。\
     插件会在 HANDOFF.md 写好后自动新开会话并切换过去续接。"
    state.steps cfg.threshold (handoff_path ())

let skeleton_handoff cfg state =
  let git_status =
    match
      run_capture
        [| "git"; "-C"; project_root (); "status"; "--short" |]
    with
    | Some text when text <> "" -> text
    | _ -> "(clean or not a git repo)"
  in
  Printf.sprintf
    {|# HANDOFF (priten-rule 自动生成骨架)

> 模型未在硬顶 %d 轮前写出 HANDOFF.md，插件按已知事实生成骨架；
> 空缺处新会话须先核实再动手，不要当作已确认。

## 1. 当前总目标与验收标准
（未知：旧会话 %s 已达 %d 轮触发交接；从 git 状态与最近文件核实目标）

## 2. 已完成改动清单
git status --short:
```
%s
```

## 3. 已运行验证与真实结果
（未知：插件无验证记录）

## 4. 未完成事项与下一步第一条指令
1. 阅读本文件与 git diff，确认进行中的改动与目标。
2. 跑相关测试确认当前状态，再继续未完成事项。

## 5. 关键约束与已排雷结论
- pirten 单会话 100 次调用上限：78~80 轮交接，规则见 AGENTS.md。
- 不要重复已完成的改动。
|}
    (hard_cap cfg) state.session_id state.steps git_status

let ensure_handoff cfg state =
  let path = handoff_path () in
  match read_file path with
  | Some text when String.length (String.trim text) > 100 -> Ok path
  | _ -> (
      match write_file_atomic path (skeleton_handoff cfg state) with
      | Ok () -> Ok path
      | Error message -> Error message)

let status_lines cfg =
  let latest =
    match latest_session () with
    | Some s ->
        Printf.sprintf
          "latest session %s: steps %d/%d (hard cap %d), tools %d%s%s"
          s.session_id s.steps cfg.threshold (hard_cap cfg) s.tools
          (if s.requested then ", handoff requested" else "")
          (if s.spawned then ", new session spawned" else "")
    | None -> "no session counted yet"
  in
  [
    Printf.sprintf "priten-rule: %s (threshold %d, hard cap %d, \
                    auto-spawn %s)"
      (if cfg.enabled then "on" else "off")
      cfg.threshold (hard_cap cfg)
      (if cfg.auto_spawn then "on" else "off");
    latest;
    "spawn model: "
    ^ Option.value (spawn_model cfg) ~default:"(host default)";
    "project root: " ^ project_root ();
    "config: " ^ config_path ();
  ]
