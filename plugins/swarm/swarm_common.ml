(* Swarm plugin server segment: pool / board / schedule /
   quota / workflow state and worker execution.
   Design: docs/SWARM-HOOKS.md. One plugin, one tool
   [swarm] (registered by server.ml, codemode=false); the
   /swarm TUI panel is a separate part reading the same
   state file. No swarm semantics in core; this module
   never touches the system prompt or tool descriptions
   of the host session (free-model gateway safe).

   State: ~/.config/opencode/swarm.json (config-dir rules
   match the other cxu-family plugins), overridable with
   OPENCODE_SWARM_STATE (alias SWARM_STATE) for tests.
   Worker logs live beside the state file in swarm-logs/
   (OPENCODE_SWARM_LOG_DIR overrides). State writes are
   atomic (tmp + rename) under an in-process mutex plus a
   cross-process lockf on swarm.json.lock, so the panel
   and the server cannot lose each other's updates. A
   corrupt state file is an explicit error, never silently
   overwritten. Unknown JSON fields (top level, config,
   worker, board, schedule) round-trip untouched so the
   panel part can carry its own fields.

   Workers are real child processes: [opencode run] in a
   dedicated git worktree (isolation), spawned via
   OPENCODE_BIN or PATH [opencode] (tests point
   OPENCODE_BIN at a mock script). pid / state / exit code
   / output tail are recorded in state; kill signals the
   worker process group; parallel is a wave join over
   terminal states. *)

exception Swarm_error of string

let fail fmt = Printf.ksprintf (fun msg -> raise (Swarm_error msg)) fmt

(* ---------- small helpers ---------- *)

let now_ms () = int_of_float (Unix.gettimeofday () *. 1000.0)

let env name =
  match Sys.getenv_opt name with
  | Some value when value <> "" -> Some value
  | _ -> None

let config_dir () =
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
                  (Filename.concat home ".config")
                  "opencode"
            | None -> ".config/opencode")

let state_path () =
  match env "OPENCODE_SWARM_STATE" with
  | Some path -> path
  | None -> (
      match env "SWARM_STATE" with
      | Some path -> path
      | None -> Filename.concat (config_dir ()) "swarm.json")

let read_file_opt path =
  try
    let ic = open_in_bin path in
    let buf = Buffer.create 4096 in
    let chunk = Bytes.create 8192 in
    let rec go () =
      match input ic chunk 0 8192 with
      | 0 -> ()
      | got ->
          Buffer.add_subbytes buf chunk 0 got;
          go ()
    in
    (try go ()
     with exn ->
       close_in_noerr ic;
       raise exn);
    close_in ic;
    Some (Buffer.contents buf)
  with _ -> None

(* ---------- i18n (cxu global language) ----------
   Plugin translation registration, following docs/I18N.md
   and the cxu-lang semantics: the shared store
   cxu-lang.json in the config dir (CXU_LANG_STORE
   overrides, OPENCODE_LOCALE pins one process, generic
   locale.json read behind it), aliases tc/zh-Hant/zh-HK
   -> zh-TW and cn/zh-Hans/zh-CN -> zh, region suffixes
   fold to the base, unsupported/unset -> en. Lookup is
   pack[locale] ?? pack[en] ?? key with {name}
   interpolation; a missing translation renders English,
   never crashes. Packs register in code (embedded en/zh
   below, so the plugin works with no files beside it)
   and external locales/<code>.json packs (flat
   key->string, cxu shape) override/extend them: beside
   the executable, in the installed plugin dir, or
   OPENCODE_SWARM_LOCALES. External packs and the store
   are stamp-checked (mtime+size) so a /cxu-lang switch
   or pack edit lands without restart. UI copy only:
   never the system prompt, tool names/descriptions, or
   model content. No plugin_sdk change was needed: the
   registration abstraction lives here, shared by the
   server and tui parts. *)

let i18n_locale_options =
  [
    ("en", "English");
    ("zh", "简体中文");
    ("zh-TW", "繁體中文");
    ("ja", "日本語");
    ("ko", "한국어");
    ("vi", "Tiếng Việt");
    ("de", "Deutsch");
    ("fr", "Français");
    ("es", "Español");
    ("pt", "Português");
  ]

let i18n_normalize raw =
  let text = String.trim raw in
  (* POSIX forms zh_TW.UTF-8 / en_US@euro fold to zh-TW/en *)
  let text =
    let cut_at sep text =
      match String.index_opt text sep with
      | Some i -> String.sub text 0 i
      | None -> text
    in
    text |> cut_at '.' |> cut_at '@'
    |> String.map (fun c -> if c = '_' then '-' else c)
  in
  let lower = String.lowercase_ascii text in
  match lower with
  | "tc" | "zh-hant" | "zh-hk" | "zh-tw" -> Some "zh-TW"
  | "cn" | "zh-hans" | "zh-cn" | "zh" -> Some "zh"
  | _ -> (
      if List.mem_assoc text i18n_locale_options then Some text
      else
        match
          List.find_opt
            (fun (code, label) ->
              String.lowercase_ascii code = lower || label = text)
            i18n_locale_options
        with
        | Some (code, _) -> Some code
        | None -> (
            match String.index_opt lower '-' with
            | Some i ->
                let base = String.sub lower 0 i in
                if List.mem_assoc base i18n_locale_options then Some base
                else None
            | None -> None))

let i18n_store_paths () =
  (match env "CXU_LANG_STORE" with Some path -> [ path ] | None -> [])
  @ [
      Filename.concat (config_dir ()) "cxu-lang.json";
      Filename.concat (config_dir ()) "locale.json";
    ]

let i18n_stamp path =
  try
    let stat = Unix.stat path in
    (stat.Unix.st_mtime, stat.Unix.st_size)
  with _ -> (0., -1)

let i18n_locale_cache : (string * (float * int) list) option ref =
  ref None

let i18n_locale_checked_at = ref 0.

let i18n_locale () =
  match env "OPENCODE_LOCALE" with
  | Some raw ->
      Option.value (i18n_normalize raw) ~default:"en"
  | None ->
      let now = Unix.gettimeofday () in
      let stamp =
        match !i18n_locale_cache with
        | Some (_, stamp) when now -. !i18n_locale_checked_at < 0.25 ->
            stamp
        | _ ->
            i18n_locale_checked_at := now;
            List.map i18n_stamp (i18n_store_paths ())
      in
      (match !i18n_locale_cache with
       | Some (code, cached) when cached = stamp -> code
       | _ ->
           let rec go = function
             | [] -> "en"
             | path :: rest ->
                 if not (Sys.file_exists path) then go rest
                 else
                   (* first existing store wins outright, like
                      cxu-lang/host: invalid -> en *)
                   match read_file_opt path with
                   | None -> "en"
                   | Some text -> (
                       match Json.parse text with
                       | Ok json -> (
                           match Json.find "locale" json with
                           | Some (Json.String raw) ->
                               Option.value (i18n_normalize raw)
                                 ~default:"en"
                           | _ -> "en")
                       | Error _ -> "en")
           in
           let code = go (i18n_store_paths ()) in
           i18n_locale_cache := Some (code, stamp);
           code)

(* Registered packs: locale -> (key -> text). Embedded
   en/zh register at load; external JSON packs merge over
   them. register_locale_pack is the plugin-facing
   registration point (a future SDK hook can call the
   same shape). *)
let i18n_packs : (string, (string, string) Hashtbl.t) Hashtbl.t =
  Hashtbl.create 8

(* t() runs on panel, slot and dialog_loading work threads:
   the external-pack rebuild clears/refills the Hashtbls, so
   serialize lookup+rebuild (Hashtbl is not thread-safe). *)
let i18n_mutex = Mutex.create ()

let apply_locale_pack code entries =
  let pack =
    match Hashtbl.find_opt i18n_packs code with
    | Some pack -> pack
    | None ->
        let pack = Hashtbl.create 64 in
        Hashtbl.replace i18n_packs code pack;
        pack
  in
  List.iter (fun (key, text) -> Hashtbl.replace pack key text) entries

(* Registered packs are remembered so an external-pack
   reload can rebuild from scratch: deleting/editing a pack
   file must unload its keys, not merge over them forever.
   That includes packs registered at runtime through
   register_locale_pack, not only the embedded ones --
   otherwise the first external stamp change silently
   dropped every runtime registration. *)
let i18n_embedded : (string * (string * string) list) list ref = ref []

let register_locale_pack code entries =
  Mutex.lock i18n_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock i18n_mutex)
    (fun () ->
      i18n_embedded := (code, entries) :: !i18n_embedded;
      apply_locale_pack code entries)

let register_embedded_pack = register_locale_pack

let () =
  register_embedded_pack "en"
    [
      ("swarm.panel.title", "swarm");
      ("swarm.panel.loading", "Loading swarm state…\nEsc to cancel");
      ("swarm.panel.working", "Working…\nEsc to cancel waiting");
      ("swarm.panel.addWorker", "Add worker…");
      ("swarm.panel.board", "Board tail…");
      ("swarm.panel.wave", "Wave progress…");
      ("swarm.panel.quota", "Quota: {status}");
      ("swarm.panel.settings", "Settings…");
      ("swarm.panel.refresh", "Refresh");
      ("swarm.panel.close", "Close");
      ("swarm.panel.back", "Back");
      ("swarm.panel.showAll", "Show all sessions (global)…");
      ("swarm.panel.showSession", "Show this session only");
      ("swarm.worker.openSession", "Open live session");
      ("swarm.worker.details", "Details");
      ("swarm.worker.setModel", "Set model…");
      ("swarm.worker.setRole", "Set role…");
      ("swarm.worker.setTier", "Set tier…");
      ("swarm.worker.land", "Land");
      ("swarm.worker.kill", "Kill");
      ("swarm.worker.retire", "Retire");
      ("swarm.worker.gone", "worker {name} is gone (retired?)");
      ("swarm.detail.model", "Model");
      ("swarm.detail.workspace", "Workspace");
      ("swarm.detail.task", "Task");
      ("swarm.detail.session", "Session");
      ("swarm.detail.gates", "Gates");
      ("swarm.detail.allocations", "Allocation history");
      ("swarm.detail.output", "Output tail");
      ("swarm.settings.title", "swarm settings");
      ("swarm.settings.maxWorkers", "pool cap (active workers)");
      ("swarm.settings.threads", "concurrency cap (running workers, 0..64; excess queues)");
      ("swarm.settings.rules", "Allocation rules");
      ("swarm.settings.stateFile", "State file");
      ("swarm.gate.review", "review");
      ("swarm.gate.test", "test");
      ("swarm.gate.acceptance", "acceptance");
      ("swarm.gate.pending", "pending");
      ("swarm.gate.passed", "passed");
      ("swarm.gate.failed", "failed");
      ("swarm.gate.changes-requested", "changes requested");
      ("swarm.gate.stale-approve", "stale approve");
      ("swarm.gate.test-error", "test error");
      ("swarm.gate.product-error", "product error");
      ("swarm.gate.off", "off");
      ("swarm.gate.required", "required");
      ("swarm.gate.pass", "Pass {gate} gate");
      ("swarm.gate.fail", "Fail {gate} gate");
      ("swarm.gate.blocked", "land blocked by gate(s): {gates}");
      ("swarm.state.running", "running");
      ("swarm.state.queued", "queued");
      ("swarm.state.idle", "idle");
      ("swarm.state.creating", "creating");
      ("swarm.state.done", "done");
      ("swarm.state.error", "error");
      ("swarm.state.killed", "killed");
      ("swarm.state.retired", "retired");
      ("swarm.board.roster", "Roster");
      ("swarm.board.posts", "Posts");
      ("swarm.board.message", "Message");
      ("swarm.board.controls", "Controls");
      ("swarm.board.noMembers", "no members yet (add a worker below)");
      ("swarm.board.noPosts", "no posts yet (posts, claims, reviews, wakeups land here)");
      ("swarm.board.keyPane", "tab switch pane");
      ("swarm.board.keyExpand", "space expand");
      ("swarm.board.keyFilter", "p filter");
      ("swarm.board.keyFollow", "f follow");
      ("swarm.board.keyZoom", "z zoom");
    ];
  register_embedded_pack "zh"
    [
      ("swarm.panel.title", "swarm 蜂群");
      ("swarm.panel.loading", "正在加载 swarm 状态…\nEsc 取消");
      ("swarm.panel.working", "处理中…\nEsc 取消等待");
      ("swarm.panel.addWorker", "添加 worker…");
      ("swarm.panel.board", "看板…");
      ("swarm.panel.wave", "波次进度…");
      ("swarm.panel.quota", "配额：{status}");
      ("swarm.panel.settings", "设置…");
      ("swarm.panel.refresh", "刷新");
      ("swarm.panel.close", "关闭");
      ("swarm.panel.back", "返回");
      ("swarm.panel.showAll", "显示全部会话（全局）…");
      ("swarm.panel.showSession", "仅显示本会话");
      ("swarm.worker.openSession", "打开实时会话");
      ("swarm.worker.details", "详情");
      ("swarm.worker.setModel", "设置模型…");
      ("swarm.worker.setRole", "设置角色…");
      ("swarm.worker.setTier", "设置档位…");
      ("swarm.worker.land", "落地合并");
      ("swarm.worker.kill", "终止");
      ("swarm.worker.retire", "退役");
      ("swarm.worker.gone", "worker {name} 已不存在（已退役？）");
      ("swarm.detail.model", "模型");
      ("swarm.detail.workspace", "工作区");
      ("swarm.detail.task", "任务");
      ("swarm.detail.session", "会话");
      ("swarm.detail.gates", "审核节点");
      ("swarm.detail.allocations", "分配历史");
      ("swarm.detail.output", "输出尾部");
      ("swarm.settings.title", "swarm 设置");
      ("swarm.settings.maxWorkers", "池上限（活跃 worker）");
      ("swarm.settings.threads", "并发上限（运行中 worker，0..64；超出排队）");
      ("swarm.settings.rules", "分配规则");
      ("swarm.settings.stateFile", "状态文件");
      ("swarm.gate.review", "需求审核");
      ("swarm.gate.test", "独立测试");
      ("swarm.gate.acceptance", "人工验收");
      ("swarm.gate.pending", "待审");
      ("swarm.gate.passed", "已通过");
      ("swarm.gate.failed", "已驳回");
      ("swarm.gate.changes-requested", "需修改");
      ("swarm.gate.stale-approve", "批准已过期");
      ("swarm.gate.test-error", "测试错误");
      ("swarm.gate.product-error", "产品错误");
      ("swarm.gate.off", "关");
      ("swarm.gate.required", "必需");
      ("swarm.gate.pass", "通过{gate}节点");
      ("swarm.gate.fail", "驳回{gate}节点");
      ("swarm.gate.blocked", "落地被节点阻断：{gates}");
      ("swarm.state.running", "运行中");
      ("swarm.state.queued", "排队中");
      ("swarm.state.idle", "空闲");
      ("swarm.state.creating", "创建中");
      ("swarm.state.done", "已完成");
      ("swarm.state.error", "出错");
      ("swarm.state.killed", "已终止");
      ("swarm.state.retired", "已退役");
      ("swarm.board.roster", "成员");
      ("swarm.board.posts", "帖子");
      ("swarm.board.message", "消息");
      ("swarm.board.controls", "控制");
      ("swarm.board.noMembers", "暂无成员（在下方添加 worker）");
      ("swarm.board.noPosts", "暂无帖子（帖子/认领/评审/唤醒会出现在这里）");
      ("swarm.board.keyPane", "tab 切换段");
      ("swarm.board.keyExpand", "space 展开");
      ("swarm.board.keyFilter", "p 过滤");
      ("swarm.board.keyFollow", "f 跟随");
      ("swarm.board.keyZoom", "z 缩放");
    ]

let i18n_external_stamp : (float * int) list ref = ref []

let i18n_external_checked_at = ref 0.

let i18n_locales_dirs () =
  (match env "OPENCODE_SWARM_LOCALES" with
   | Some dir -> [ dir ]
   | None -> [])
  @ [
      Filename.concat (Filename.dirname Sys.executable_name) "locales";
      Filename.concat
        (Filename.concat (Filename.concat (config_dir ()) "plugin")
           "swarm")
        "locales";
      (* no cwd-relative dirs: a repo the user merely opens
         must not plant locales/*.json that relabel panel
         actions (Land/Kill) -- beside-exe and the config
         plugin dir cover packaged and in-repo builds *)
    ]

let i18n_load_external () =
  (* t() runs per worker_to_json, including inside state
     saves under the lock: stamp-check at most 4x/s, the
     same throttle as the locale store. *)
  let now = Unix.gettimeofday () in
  if now -. !i18n_external_checked_at >= 0.25 then begin
  i18n_external_checked_at := now;
  let dirs = i18n_locales_dirs () in
  let files =
    List.concat_map
      (fun dir ->
        List.map
          (fun (code, _) -> (code, Filename.concat dir (code ^ ".json")))
          i18n_locale_options)
      dirs
  in
  let stamp = List.map (fun (_, path) -> i18n_stamp path) files in
  if stamp <> !i18n_external_stamp then begin
    i18n_external_stamp := stamp;
    (* rebuild: embedded first, then external packs from
       lowest to highest priority (dirs are listed highest
       first -- OPENCODE_SWARM_LOCALES, beside exe, ...,
       cwd locales last -- so apply them in reverse and
       the highest-priority pack wins per key) *)
    Hashtbl.clear i18n_packs;
    List.iter
      (fun (code, entries) -> apply_locale_pack code entries)
      (List.rev !i18n_embedded);
    List.iter
      (fun (code, path) ->
        match read_file_opt path with
        | None -> ()
        | Some text -> (
            match Json.parse text with
            | Ok (Json.Object fields) ->
                apply_locale_pack code
                  (List.filter_map
                     (fun (key, value) ->
                       match value with
                       | Json.String text -> Some (key, text)
                       | _ -> None)
                     fields)
            | _ -> ()))
      (List.rev files)
  end
  end

let i18n_interpolate text values =
  List.fold_left
    (fun acc (name, value) ->
      let needle = "{" ^ name ^ "}" in
      (* scan forward past each inserted value: a value
         containing its own {name} must not loop forever *)
      let nlen = String.length needle in
      let rec replace_from pos text =
        let tlen = String.length text in
        let rec find i =
          if i + nlen > tlen then None
          else if String.sub text i nlen = needle then Some i
          else find (i + 1)
        in
        match find pos with
        | None -> text
        | Some i ->
            replace_from (i + String.length value)
              (String.sub text 0 i ^ value
              ^ String.sub text (i + nlen) (tlen - i - nlen))
      in
      replace_from 0 acc)
    text values

(* t(key): pack[locale] ?? pack[en] ?? key, interpolated.
   zh-TW falls back to zh before en (same script family),
   other locales straight to en. *)
let t ?(values = []) key =
  Mutex.lock i18n_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock i18n_mutex)
    (fun () ->
  i18n_load_external ();
  let locale = i18n_locale () in
  let lookup code =
    match Hashtbl.find_opt i18n_packs code with
    | Some pack -> Hashtbl.find_opt pack key
    | None -> None
  in
  let text =
    match lookup locale with
    | Some text -> text
    | None -> (
        match (if locale = "zh-TW" then lookup "zh" else None) with
        | Some text -> text
        | None -> Option.value (lookup "en") ~default:key)
  in
  i18n_interpolate text values)

(* Unknown states/statuses from a hand-edited or newer state
   file must surface raw, never as the i18n key itself
   (t falls back to the key when no pack defines it). *)
let label_or_raw prefix value =
  let key = prefix ^ value in
  let label = t key in
  if label = key then value else label

let state_label state = label_or_raw "swarm.state." state

let gate_status_label status =
  if status = "" then t "swarm.gate.off"
  else label_or_raw "swarm.gate." status

let logs_dir () =
  match env "OPENCODE_SWARM_LOG_DIR" with
  | Some dir -> dir
  | None -> Filename.concat (Filename.dirname (state_path ())) "swarm-logs"

let rec mkdir_p dir =
  if dir <> "" && dir <> "." && not (Sys.file_exists dir) then begin
    mkdir_p (Filename.dirname dir);
    try Unix.mkdir dir 0o755
    with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
  end

(* UTF-8-safe truncation: a byte cut through a multibyte
   character (Chinese task text in an auto-commit subject,
   a queued-task preview) produced mojibake / invalid UTF-8
   in git log and JSON. Cut at most [max_bytes], then back
   off any incomplete trailing sequence; a leading run of
   continuation bytes (tail read starting mid-character)
   is dropped the same way. Invalid bytes elsewhere are
   left as-is -- this only fixes the cut point. *)
let utf8_truncate text max_bytes =
  let len = String.length text in
  if max_bytes <= 0 then ""
  else if len <= max_bytes then text
  else
    (* walk whole characters while they fit *)
    let rec walk i =
      if i >= max_bytes then i
      else
        let lead = Char.code text.[i] in
        let need =
          if lead >= 0xF0 then 4
          else if lead >= 0xE0 then 3
          else if lead >= 0xC0 then 2
          else 1
        in
        if i + need > max_bytes then i else walk (i + need)
    in
    String.sub text 0 (walk 0)

let utf8_drop_leading_continuation text =
  let len = String.length text in
  let i = ref 0 in
  while
    !i < len
    && (let c = Char.code text.[!i] in
        c >= 0x80 && c < 0xC0)
  do
    incr i
  done;
  if !i = 0 then text else String.sub text !i (len - !i)

(* output_tail is a tail: a host session's full last
   assistant text stored whole would bloat every state
   rewrite. Keep the last 4000 bytes, UTF-8 cut-safe. *)
let output_tail_of text =
  let len = String.length text in
  if len <= 4000 then text
  else
    utf8_drop_leading_continuation
      (String.sub text (len - 4000) 4000)

(* One-line subject for commit messages: newlines in the
   task text must not split the subject, and the cut must
   not split a UTF-8 character. *)
let commit_subject text max_bytes =
  let flat =
    String.map (fun c -> if c = '\n' || c = '\r' || c = '\t' then ' ' else c) text
  in
  utf8_truncate (String.trim flat) max_bytes

(* Last [max_bytes] of [path], read by seeking to the tail:
   worker logs are append-only and unbounded during a run, so
   reading the whole file to return 4KB made refresh memory
   proportional to log size (128MiB log -> >500MiB RSS growth
   through Buffer doubling). Memory here is O(max_bytes). *)
let tail_of_file path max_bytes =
  if max_bytes <= 0 then ""
  else
    try
      let fd = Unix.openfile path [ Unix.O_RDONLY ] 0 in
      Fun.protect
        ~finally:(fun () -> try Unix.close fd with _ -> ())
        (fun () ->
          let size = (Unix.fstat fd).Unix.st_size in
          let want = min size max_bytes in
          if want <= 0 then ""
          else begin
            ignore (Unix.lseek fd (size - want) Unix.SEEK_SET);
            let buf = Bytes.create want in
            let rec fill offset =
              if offset >= want then offset
              else
                match Unix.read fd buf offset (want - offset) with
                | 0 -> offset (* truncated under us: return what we have *)
                | got -> fill (offset + got)
            in
            utf8_drop_leading_continuation
              (Bytes.sub_string buf 0 (fill 0))
          end)
    with _ -> ""

(* Worker log rotation, checked at spawn before appending:
   a log over the size cap rotates to <log>.1, shifting older
   copies up; copies beyond the keep count are dropped.
   Defaults: cap 4 MiB, keep 3 rotated copies (so at most
   ~16 MiB per worker name on disk). Overrides:
   OPENCODE_SWARM_LOG_MAX_BYTES, OPENCODE_SWARM_LOG_KEEP
   (keep 0 = delete the oversized log instead of rotating).
   A single run may exceed the cap while running; the tail
   read above stays bounded regardless, and the next spawn
   rotates. Renaming under a just-killed worker's still-open
   fd is safe: its late writes land in the rotated file. *)
let log_max_bytes () =
  match env "OPENCODE_SWARM_LOG_MAX_BYTES" with
  | Some text -> (
      match int_of_string_opt text with
      | Some value when value > 0 -> value
      | _ -> 4 * 1024 * 1024)
  | None -> 4 * 1024 * 1024

let log_keep () =
  match env "OPENCODE_SWARM_LOG_KEEP" with
  | Some text -> (
      match int_of_string_opt text with
      | Some value when value >= 0 -> value
      | _ -> 3)
  | None -> 3

let rotate_log_if_needed path =
  try
    let size = (Unix.stat path).Unix.st_size in
    if size > log_max_bytes () then begin
      let keep = log_keep () in
      if keep = 0 then Unix.unlink path
      else begin
        (try Unix.unlink (Printf.sprintf "%s.%d" path keep) with _ -> ());
        for index = keep - 1 downto 1 do
          try
            Unix.rename
              (Printf.sprintf "%s.%d" path index)
              (Printf.sprintf "%s.%d" path (index + 1))
          with _ -> ()
        done;
        Unix.rename path (path ^ ".1")
      end
    end
  with _ -> ()

(* ---------- JSON field access ---------- *)

let jstr name json =
  match Json.find name json with
  | Some (Json.String value) when value <> "" -> Some value
  | _ -> None

let jstr_any names json =
  List.find_map (fun name -> jstr name json) names

(* Present-but-empty is a real value for clearable fields
   (model/agent): the panel's "Clear — opencode default"
   sends "", and [jstr] dropping it made the clear a silent
   no-op (config kept the old model, a dispatch re-allocated
   instead of using the default). Trimmed, so a whitespace
   model/agent is a clear, never a stored " " id. *)
let jstr_present name json =
  match Json.find name json with
  | Some (Json.String value) -> Some (String.trim value)
  | _ -> None

(* A whitespace-only prompt is no prompt: it spawned a
   worker whose whole brief was blank, and shadowed a real
   task in a later alias field. Skip blank aliases. *)
let prompt_text input =
  List.find_map
    (fun name ->
      match jstr name input with
      | Some prompt when String.trim prompt <> "" -> Some prompt
      | _ -> None)
    [ "prompt"; "task"; "text"; "message" ]

let jint name json =
  match Json.find name json with
  | Some value -> Json.as_int value
  | None -> None

(* Float field access: quota used/limit are USD amounts
   (1.25 / 1.00), so they must never go through [jint] --
   Json.as_int rejects non-integers, which read an
   exhausted 1.25 >= 1.00 as "no numbers" (audit P1). *)
let jfloat name json =
  match Json.find name json with
  | Some value -> Json.as_float value
  | None -> None

let jbool name json =
  match Json.find name json with
  | Some (Json.Bool value) -> Some value
  | _ -> None

let jobj name json =
  match Json.find name json with
  | Some (Json.Object _ as value) -> Some value
  | _ -> None

let jarr name json =
  match Json.find name json with
  | Some (Json.Array items) -> Some items
  | _ -> None

let num value = Json.Number (string_of_int value)
let str value = Json.String value
let opt_str = function Some value -> Json.String value | None -> Json.Null
let opt_num = function Some value -> num value | None -> Json.Null

let extras_of known = function
  | Json.Object fields ->
      List.filter (fun (key, _) -> not (List.mem key known)) fields
  | _ -> []

(* ---------- state types ---------- *)

type config = {
  mutable max_workers : int;
  mutable threads : int;
    (* concurrency cap: max simultaneously running workers.
       0 = unlimited (pool cap only). User-named 2026-12-26
       via /swarm-threads; range 0..64 so 32 is usable.
       Setting threads above maxWorkers raises maxWorkers to
       match, so the pool cap never blocks the concurrency
       the user asked for. *)
  mutable coordinator_model : string;
  mutable worker_model : string;
  mutable reviewer_model : string;
  mutable tier_cheap : string;
  mutable tier_standard : string;
  mutable tier_strong : string;
  mutable wakeup_interval_ms : int;
  mutable require_review : bool;
  mutable require_test : bool;
  mutable require_acceptance : bool;
  mutable gate_max_rounds : int;
  mutable fixed_pool_size : int;
    (* fixed worker pool (user 2027-01-01 efficiency
       feedback): default 3 long-lived workers reused by
       module affinity instead of a fresh worker per round *)
  mutable task_file_limit : int;
    (* default per-round task granularity cap: max files
       in one scoped dispatch (0 = unlimited) *)
  mutable require_audit : bool;
    (* coordinator independent audit must pass before land
       for scoped/fixed workers (default on) *)
    (* review/test/acceptance fail-fix-retest loop cap:
       after this many failed/changes rounds on one gate,
       the same reviewer may not simply re-review again --
       change reviewer or record a plan change. 0 =
       unlimited. Default 3. *)
    (* optional land gates (default off): 需求审核 /
       独立 test / 人工验收. When on, a worker's gate must
       be passed before land; pending/failed blocks land
       with the gate named. *)
  config_extras : (string * Json.t) list;
}

type gate = {
  mutable gate_status : string;
    (* "" (not required / not started) | pending | passed |
       failed | changes-requested *)
  mutable gate_note : string;
  mutable gate_by : string;
    (* reviewer who gave the last verdict; a failed/
       changes gate is re-reviewed by the SAME reviewer
       after the fix, until the round cap forces a change
       of reviewer or plan *)
  mutable gate_at : int;
  mutable gate_evidence : string;
    (* precise evidence for a fail/changes verdict:
       file/line and/or test output, never a bare opinion *)
  mutable gate_file : string;
  mutable gate_line : int;
  mutable gate_classification : string;
    (* "" | test-error | product-error: a failing test
       caused by the test itself vs the product code *)
  mutable gate_rounds : int;
    (* failed/changes rounds so far in this loop *)
  mutable gate_run_id : int;
    (* run the verdict applies to; a new run (new changes)
       clears an old approve *)
  mutable gate_committed_sha : string;
    (* commit the verdict applies to; new commits after a
       pass make the approve stale *)
}

let empty_gate () =
  {
    gate_status = "";
    gate_note = "";
    gate_by = "";
    gate_at = 0;
    gate_evidence = "";
    gate_file = "";
    gate_line = 0;
    gate_classification = "";
    gate_rounds = 0;
    gate_run_id = 0;
    gate_committed_sha = "";
  }

type worker = {
  name : string;
  mutable role : string;
  mutable model : string;
  mutable model_rule : string;
    (* display string for the rule that fired; scheduling
       decisions must use [model_source], never this text
       (the panel used to write "explicit (panel)" here and
       the scheduler only recognised exact "explicit", so a
       panel-picked model was silently re-allocated away) *)
  mutable model_source : string;
    (* unified allocation source, JSON "modelSource":
       "explicit" (tool/dispatch model) | "panel" (picked in
       the /swarm panel) | "tier" (explicit cost tier) |
       "auto" (auto-tier / role default) | "" (none recorded).
       explicit/panel/tier assignments stick across runs. *)
  mutable tier : string;
  mutable task_kind : string;
  mutable agent : string;
  mutable state : string;
    (* creating | idle | running | done | error | killed | retired *)
  mutable pid : int option;
  mutable session_id : string;
  mutable worktree : string;
  mutable branch : string;
  mutable base_ref : string;
    (* ref the branch was created from (baseRef, default
       HEAD); "" = shared/legacy record. Kept so a later
       dispatch naming a different baseRef mismatch-checks
       like branch/repo instead of silently reusing a
       worktree branched off another ref. *)
  mutable repo : string;
  mutable task : string;
  mutable output_tail : string;
  mutable exit_code : int option;
  mutable log_path : string;
  created_at : int;
  mutable updated_at : int;
  mutable started_at : int option;
  mutable finished_at : int option;
  mutable kill_requested : bool;
  mutable allocations : Json.t list;
  mutable isolation : string;
    (* worktree | worktree-auto-init | shared | degraded-shared (git unavailable) *)
  mutable land_status : string;
    (* "" | committed | landed | conflict | nothing-to-land *)
  mutable committed_sha : string;
  mutable landed_sha : string;
  mutable landed_target : string;
    (* branch the landed merge went into; a re-land naming a
       different target is a new merge, not alreadyLanded *)
  mutable queued_order : int;
    (* FIFO order while state = "queued" (0 = not queued) *)
  mutable queued_input : Json.t;
    (* allocation/agent fields of the queued dispatch
       (model/tier/role/kind/taskKind/quota/agent), applied
       at queue time and kept until promotion so the run
       that finally spawns is the run that was asked for;
       Json.Null = not queued (or a pre-fix queued record) *)
  mutable coordinator_session_id : string;
    (* coordinator session this worker belongs to
       (coordinatorSessionID): set at create/dispatch from
       the tool/panel context sessionID, rebound when a new
       coordinator dispatches the worker. "" = legacy/unbound
       (pre-binding records, or no session context): shown
       only in the explicit global view, never as residue in
       a new conversation's panel (user 2026-12-26). *)
  mutable queued_parent_session_id : string;
    (* coordinator session that queued the dispatch;
       promotion must spawn under it, not under whoever
       happens to trigger the promotion *)
  mutable interrupted : bool;
    (* last run was interrupted (pool.interrupt / retry of a
       running worker), not killed for good: pool.retry
       re-dispatches it in the SAME worktree, uncommitted
       changes kept. State stays "killed" so the panel and
       land-force semantics do not need a new state. *)
  gate_review : gate;
  gate_test : gate;
  gate_acceptance : gate;
  mutable requested_name : string;
    (* name the coordinator asked for when it differed from
       [name]: a retired name is never reused, the new
       worker is auto-incremented (foo -> foo-2 -> foo-3)
       instead of erroring, and this records the ask. *)
  mutable run_id : int;
    (* task run generation (taskRunId): bumped on every
       new dispatch (queued or immediate) so a late
       callback from the previous run -- worker-done
       event, auto-commit, land, spawn record -- can
       tell it is stale and must not touch the new run.
       0 = never dispatched (pre-fix records too). *)
  mutable module_name : string;
    (* module affinity for the fixed pool: tasks naming
       this module reuse this worker/session/worktree *)
  mutable fixed_slot : int;
    (* 0 = not a fixed-pool member; 1..fixedPoolSize *)
  mutable round_no : int;
    (* completed+current rounds on this fixed worker *)
  mutable files_scope : string list;
    (* explicit file list for the current round *)
  mutable file_report : Json.t;
    (* per-file done|partial|not-started report *)
  mutable queued_at : int;
  mutable dispatch_at : int;
  mutable audit_status : string;
    (* "" | passed | failed (coordinator independent audit) *)
  mutable audit_note : string;
  mutable audit_at : int;
  mutable audit_run_id : int;
  mutable audit_sha : string;
  mutable audit_ms : int;
  mutable empty_retries : int;
  mutable delivery_status : string;
  mutable generation : int;
    (* name generation: retired name reuses same name with
       generation+1; identity (name+module) decoupled from
       batch (generation+run) *)
  mutable ceremony : string;
    (* light | full: small scoped tasks skip claim/review/
       audit ceremony; large/transcribe/audit work is full *)
  mutable variant : string;
  mutable resume_session_id : string;
  mutable usage : Json.t;
    (* last host session.usage aggregate for this worker's
       session (user 2027-01-01 per-worker token usage):
       {available,steps,input,output,reasoning,cacheRead,
       cacheWrite,costs:[{currency,amount}],fetchedAt} or
       Null when never fetched. available=false is shown
       as an em dash, never fabricated zeroes. *)
  worker_extras : (string * Json.t) list;
}

type board_entry = {
  seq : int;
  channel : string;
  kind : string;
  text : string;
  from_ : string;
  to_ : string;
  task_id : string;
  claim_ref : string;
  meta : Json.t;
  board_created_at : int;
  board_extras : (string * Json.t) list;
}

type schedule = {
  id : string;
  mutable at_ms : int;
  mutable event : string;
  mutable channel : string;
  mutable fired : bool;
  schedule_created_at : int;
  schedule_extras : (string * Json.t) list;
}

type state = {
  config : config;
  mutable workers : worker list;
  mutable retired_names : string list;
  mutable board : board_entry list;
  mutable schedules : schedule list;
  mutable next_seq : int;
  mutable next_worker : int;
  mutable next_schedule : int;
  mutable last_quota : Json.t option;
  mutable quota_checked_at : int option;
  mutable ledger : Json.t list;
    (* coverage ledger entries (upstream->target) *)
  mutable interfaces : Json.t list;
    (* registered cross-module interface contracts *)
  mutable rounds : Json.t list;
    (* per-round efficiency metrics, newest last, capped *)
  state_extras : (string * Json.t) list;
}

let default_config () =
  {
    max_workers =
      (match env "OPENCODE_SWARM_MAX_WORKERS" with
       | Some raw -> (
           match int_of_string_opt raw with
           | Some value when value > 0 -> value
           | _ -> 12)
       | None -> 12);
    threads =
      (match env "OPENCODE_SWARM_THREADS" with
       | Some raw -> (
           match int_of_string_opt raw with
           | Some value when value >= 0 && value <= 64 -> value
           | _ -> 0)
       | None -> 0);
    coordinator_model = "";
    worker_model = "";
    reviewer_model = "";
    tier_cheap = "";
    tier_standard = "";
    tier_strong = "";
    wakeup_interval_ms = 0;
    require_review = false;
    require_test = false;
    require_acceptance = false;
    gate_max_rounds = 3;
    fixed_pool_size = 3;
    task_file_limit = 8;
    require_audit = true;
    config_extras = [];
  }

let empty_state () =
  {
    config = default_config ();
    workers = [];
    retired_names = [];
    board = [];
    schedules = [];
    next_seq = 1;
    next_worker = 1;
    next_schedule = 1;
    last_quota = None;
    quota_checked_at = None;
    ledger = [];
    interfaces = [];
    rounds = [];
    state_extras = [];
  }

let config_known =
  [
    "maxWorkers";
    "threads";
    "models";
    "tiers";
    "wakeupIntervalMs";
    "coordinatorModel";
    "workerModel";
    "reviewerModel";
    "gates";
    "requireReview";
    "requireTest";
    "requireAcceptance";
    "gateMaxRounds";
    "fixedPoolSize";
    "taskFileLimit";
    "requireAudit";
  ]

let config_of_json json =
  let base = default_config () in
  let models = Option.value (jobj "models" json) ~default:(Json.Object []) in
  let tiers = Option.value (jobj "tiers" json) ~default:(Json.Object []) in
  let pick names sources fallback =
    match
      List.find_map (fun source -> jstr_any names source) sources
    with
    | Some value -> value
    | None -> fallback
  in
  {
    max_workers =
      (match jint "maxWorkers" json with
       | Some value when value > 0 -> value
       | _ -> base.max_workers);
    threads =
      (match jint "threads" json with
       | Some value when value >= 0 && value <= 64 -> value
       | _ -> base.threads);
    coordinator_model =
      pick [ "coordinator" ] [ models ] (pick [ "coordinatorModel" ] [ json ] "");
    worker_model =
      pick [ "worker" ] [ models ] (pick [ "workerModel" ] [ json ] "");
    reviewer_model =
      pick [ "reviewer" ] [ models ] (pick [ "reviewerModel" ] [ json ] "");
    tier_cheap = pick [ "cheap" ] [ tiers ] "";
    tier_standard = pick [ "standard" ] [ tiers ] "";
    tier_strong = pick [ "strong" ] [ tiers ] "";
    wakeup_interval_ms =
      Option.value (jint "wakeupIntervalMs" json) ~default:0;
    require_review =
      (let gates = Option.value (jobj "gates" json) ~default:(Json.Object []) in
       Option.value
         (match jbool "requireReview" gates with
          | Some _ as v -> v
          | None -> jbool "requireReview" json)
         ~default:false);
    require_test =
      (let gates = Option.value (jobj "gates" json) ~default:(Json.Object []) in
       Option.value
         (match jbool "requireTest" gates with
          | Some _ as v -> v
          | None -> jbool "requireTest" json)
         ~default:false);
    require_acceptance =
      (let gates = Option.value (jobj "gates" json) ~default:(Json.Object []) in
       Option.value
         (match jbool "requireAcceptance" gates with
          | Some _ as v -> v
          | None -> jbool "requireAcceptance" json)
         ~default:false);
    gate_max_rounds =
      (let gates = Option.value (jobj "gates" json) ~default:(Json.Object []) in
       match
         match jint "maxRounds" gates with
         | Some _ as v -> v
         | None -> jint "gateMaxRounds" json
       with
       | Some value when value >= 0 -> value
       | _ -> 3);
    fixed_pool_size =
      (match jint "fixedPoolSize" json with
       | Some value when value >= 0 && value <= 64 -> value
       | _ -> base.fixed_pool_size);
    task_file_limit =
      (match jint "taskFileLimit" json with
       | Some value when value >= 0 && value <= 1000 -> value
       | _ -> base.task_file_limit);
    require_audit =
      Option.value (jbool "requireAudit" json) ~default:true;
    config_extras = extras_of config_known json;
  }

let config_to_json (cfg : config) =
  Json.Object
    ([
       ("maxWorkers", num cfg.max_workers);
       ("threads", num cfg.threads);
       ( "models",
         Json.Object
           [
             ("coordinator", str cfg.coordinator_model);
             ("worker", str cfg.worker_model);
             ("reviewer", str cfg.reviewer_model);
           ] );
       ( "tiers",
         Json.Object
           [
             ("cheap", str cfg.tier_cheap);
             ("standard", str cfg.tier_standard);
             ("strong", str cfg.tier_strong);
           ] );
       ("wakeupIntervalMs", num cfg.wakeup_interval_ms);
       ("fixedPoolSize", num cfg.fixed_pool_size);
       ("taskFileLimit", num cfg.task_file_limit);
       ("requireAudit", Json.Bool cfg.require_audit);
       ( "gates",
         Json.Object
           [
             ("requireReview", Json.Bool cfg.require_review);
             ("requireTest", Json.Bool cfg.require_test);
             ("requireAcceptance", Json.Bool cfg.require_acceptance);
             ("maxRounds", num cfg.gate_max_rounds);
           ] );
     ]
    @ cfg.config_extras)

(* Legacy state has no modelSource: derive it once from
   the old display rule so pre-fix assignments keep their
   meaning -- in particular "explicit (panel)" (written by
   the panel) is a fixed manual pick, exactly like
   "explicit". The derived value is written back on the
   next save, so the display string is only read here. *)
let model_source_of_rule = function
  | "" -> ""
  | "explicit" -> "explicit"
  | "explicit (panel)" -> "panel"
  | rule
    when String.length rule > 5 && String.sub rule 0 5 = "tier:" ->
      "tier"
  | _ -> "auto"

let worker_known =
  [
    "name";
    "role";
    "model";
    "modelRule";
    "modelSource";
    "tier";
    "taskKind";
    "agent";
    "state";
    "pid";
    "sessionID";
    "worktree";
    "branch";
    "baseRef";
    "repo";
    "task";
    "outputTail";
    "exitCode";
    "logPath";
    "createdAt";
    "updatedAt";
    "startedAt";
    "finishedAt";
    "allocations";
    "killRequested";
    "isolation";
    "landStatus";
    "committedSha";
    "landedSha";
    "landedTarget";
    "queuedOrder";
    "queuedInput";
    "coordinatorSessionID";
    "queuedParentSessionID";
    "taskRunId";
    "interrupted";
    "requestedName";
    "gates";
    "stateLabel";
    "module";
    "fixedSlot";
    "round";
    "filesScope";
    "fileReport";
    "queuedAt";
    "dispatchAt";
    "audit";
    "emptyRetries";
    "deliveryStatus";
    "generation";
    "ceremony";
    "variant";
    "resumeSessionID";
    "usage";
  ]

let gate_of_json json name =
  let gates = Option.value (jobj "gates" json) ~default:(Json.Object []) in
  let g = Option.value (jobj name gates) ~default:(Json.Object []) in
  {
    gate_status = Option.value (jstr "status" g) ~default:"";
    gate_note = Option.value (jstr "note" g) ~default:"";
    gate_by = Option.value (jstr "by" g) ~default:"";
    gate_at = Option.value (jint "at" g) ~default:0;
    gate_evidence = Option.value (jstr "evidence" g) ~default:"";
    gate_file = Option.value (jstr "file" g) ~default:"";
    gate_line = Option.value (jint "line" g) ~default:0;
    gate_classification =
      Option.value (jstr "classification" g) ~default:"";
    gate_rounds = Option.value (jint "rounds" g) ~default:0;
    gate_run_id = Option.value (jint "runId" g) ~default:0;
    gate_committed_sha =
      Option.value (jstr "committedSha" g) ~default:"";
  }

let worker_of_json json =
  match jstr "name" json with
  | None -> None
  | Some name ->
      let text field =
        Option.value (jstr field json) ~default:""
      in
      Some
        {
          name;
          role = (match jstr "role" json with Some r -> r | None -> "worker");
          model = text "model";
          model_rule = text "modelRule";
          model_source =
            (match jstr "modelSource" json with
             | Some source -> source
             | None -> model_source_of_rule (text "modelRule"));
          tier = text "tier";
          task_kind = text "taskKind";
          agent = text "agent";
          state =
            (match jstr "state" json with Some s -> s | None -> "idle");
          pid =
            (match jint "pid" json with
             | Some pid when pid > 1 -> Some pid
             | _ -> None);
          session_id = text "sessionID";
          worktree = text "worktree";
          branch = text "branch";
          base_ref = text "baseRef";
          repo = text "repo";
          task = text "task";
          output_tail = text "outputTail";
          exit_code = jint "exitCode" json;
          log_path = text "logPath";
          created_at = Option.value (jint "createdAt" json) ~default:0;
          updated_at = Option.value (jint "updatedAt" json) ~default:0;
          started_at = jint "startedAt" json;
          finished_at = jint "finishedAt" json;
          kill_requested =
            Option.value (jbool "killRequested" json) ~default:false;
          allocations = Option.value (jarr "allocations" json) ~default:[];
          isolation = text "isolation";
          land_status = text "landStatus";
          committed_sha = text "committedSha";
          landed_sha = text "landedSha";
          landed_target = text "landedTarget";
          queued_order = Option.value (jint "queuedOrder" json) ~default:0;
          queued_input =
            (match Json.find "queuedInput" json with
             | Some value -> value
             | None -> Json.Null);
          coordinator_session_id =
            (match text "coordinatorSessionID" with
             | "" -> text "queuedParentSessionID"
             | id -> id);
          queued_parent_session_id = text "queuedParentSessionID";
          gate_review = gate_of_json json "review";
          gate_test = gate_of_json json "test";
          gate_acceptance = gate_of_json json "acceptance";
          interrupted =
            Option.value (jbool "interrupted" json) ~default:false;
          requested_name = text "requestedName";
          run_id = Option.value (jint "taskRunId" json) ~default:0;
          module_name = text "module";
          fixed_slot = Option.value (jint "fixedSlot" json) ~default:0;
          round_no = Option.value (jint "round" json) ~default:0;
          files_scope =
            (Option.value (jarr "filesScope" json) ~default:[]
            |> List.filter_map Json.as_string);
          file_report =
            (match Json.find "fileReport" json with
             | Some value -> value
             | None -> Json.Null);
          queued_at = Option.value (jint "queuedAt" json) ~default:0;
          dispatch_at = Option.value (jint "dispatchAt" json) ~default:0;
          audit_status =
            (match jobj "audit" json with
             | Some audit -> Option.value (jstr "status" audit) ~default:""
             | None -> "");
          audit_note =
            (match jobj "audit" json with
             | Some audit -> Option.value (jstr "note" audit) ~default:""
             | None -> "");
          audit_at =
            (match jobj "audit" json with
             | Some audit -> Option.value (jint "at" audit) ~default:0
             | None -> 0);
          audit_run_id =
            (match jobj "audit" json with
             | Some audit -> Option.value (jint "runId" audit) ~default:0
             | None -> 0);
          audit_sha =
            (match jobj "audit" json with
             | Some audit -> Option.value (jstr "sha" audit) ~default:""
             | None -> "");
          audit_ms =
            (match jobj "audit" json with
             | Some audit -> Option.value (jint "ms" audit) ~default:0
             | None -> 0);
          empty_retries =
            Option.value (jint "emptyRetries" json) ~default:0;
          delivery_status = text "deliveryStatus";
          generation =
            max 1 (Option.value (jint "generation" json) ~default:1);
          ceremony = text "ceremony";
          variant = text "variant";
          resume_session_id = text "resumeSessionID";
          usage =
            (match Json.find "usage" json with
             | Some value -> value
             | None -> Json.Null);
          worker_extras = extras_of worker_known json;
        }

let worker_to_json ?cfg (w : worker) =
  Json.Object
    ([
       ("name", str w.name);
       ("role", str w.role);
       ("model", str w.model);
       ("modelRule", str w.model_rule);
       ("modelSource", str w.model_source);
       ("tier", str w.tier);
       ("taskKind", str w.task_kind);
       ("agent", str w.agent);
       ("state", str w.state);
       ("pid", opt_num w.pid);
       ("sessionID", str w.session_id);
       ("worktree", str w.worktree);
       ("branch", str w.branch);
       ("baseRef", str w.base_ref);
       ("repo", str w.repo);
       ("task", str w.task);
       ("outputTail", str w.output_tail);
       ("exitCode", opt_num w.exit_code);
       ("logPath", str w.log_path);
       ("createdAt", num w.created_at);
       ("updatedAt", num w.updated_at);
       ("startedAt", opt_num w.started_at);
       ("finishedAt", opt_num w.finished_at);
       ("killRequested", Json.Bool w.kill_requested);
       ("allocations", Json.Array w.allocations);
       ("isolation", str w.isolation);
       ("landStatus", str w.land_status);
       ("committedSha", str w.committed_sha);
       ("landedSha", str w.landed_sha);
       ("landedTarget", str w.landed_target);
       ("queuedOrder", num w.queued_order);
       ("queuedInput", w.queued_input);
       ("coordinatorSessionID", str w.coordinator_session_id);
       ("queuedParentSessionID", str w.queued_parent_session_id);
       ("taskRunId", num w.run_id);
       ("interrupted", Json.Bool w.interrupted);
       ("requestedName", str w.requested_name);
       ("module", str w.module_name);
       ("fixedSlot", num w.fixed_slot);
       ("round", num w.round_no);
       ("filesScope", Json.Array (List.map str w.files_scope));
       ("fileReport", w.file_report);
       ("queuedAt", num w.queued_at);
       ("dispatchAt", num w.dispatch_at);
       ( "audit",
         Json.Object
           [
             ("status", str w.audit_status);
             ("note", str w.audit_note);
             ("at", num w.audit_at);
             ("runId", num w.audit_run_id);
             ("sha", str w.audit_sha);
             ("ms", num w.audit_ms);
           ] );
       ("emptyRetries", num w.empty_retries);
       ("deliveryStatus", str w.delivery_status);
       ("generation", num w.generation);
       ("ceremony", str w.ceremony);
       ("variant", str w.variant);
       ("resumeSessionID", str w.resume_session_id);
       ("usage", w.usage);
       ("stateLabel", str (state_label w.state));
       ( "gates",
         Json.Object
           (List.map
              (fun (name, (g : gate)) ->
                ( name,
                  Json.Object
                    [
                      ("status", str g.gate_status);
                      ( "statusLabel",
                        str
                          (gate_status_label
                             (* effective status, as land/panel see
                                it: required-but-unrecorded is
                                pending (not "off"), a pass for an
                                older run is stale *)
                             (let required =
                                match cfg with
                                | None -> false
                                | Some cfg -> (
                                    match name with
                                    | "review" -> cfg.require_review
                                    | "test" -> cfg.require_test
                                    | _ -> cfg.require_acceptance)
                              in
                              if g.gate_status = "" then
                                if required then "pending" else ""
                              else if
                                g.gate_status = "passed" && required
                                && g.gate_run_id <> 0
                                && g.gate_run_id <> w.run_id
                              then "stale-approve"
                              else g.gate_status)) );
                      ("note", str g.gate_note);
                      ("by", str g.gate_by);
                      ("at", num g.gate_at);
                      ("evidence", str g.gate_evidence);
                      ("file", str g.gate_file);
                      ("line", num g.gate_line);
                      ("classification", str g.gate_classification);
                      ("rounds", num g.gate_rounds);
                      ("runId", num g.gate_run_id);
                      ("committedSha", str g.gate_committed_sha);
                    ] ))
              [
                ("review", w.gate_review);
                ("test", w.gate_test);
                ("acceptance", w.gate_acceptance);
              ]) );
     ]
    @ w.worker_extras)

let board_known =
  [
    "seq";
    "channel";
    "kind";
    "text";
    "from";
    "to";
    "taskId";
    "claimRef";
    "meta";
    "createdAt";
  ]

let board_of_json json =
  match jint "seq" json with
  | None -> None
  | Some seq ->
      let text field = Option.value (jstr field json) ~default:"" in
      Some
        {
          seq;
          channel =
            (match jstr "channel" json with
             | Some c -> c
             | None -> "swarm");
          kind = (match jstr "kind" json with Some k -> k | None -> "message");
          text = text "text";
          from_ = text "from";
          to_ = text "to";
          task_id = text "taskId";
          claim_ref = text "claimRef";
          meta =
            (match Json.find "meta" json with
             | Some value -> value
             | None -> Json.Null);
          board_created_at =
            Option.value (jint "createdAt" json) ~default:0;
          board_extras = extras_of board_known json;
        }

let board_to_json (entry : board_entry) =
  Json.Object
    ([
       ("seq", num entry.seq);
       ("channel", str entry.channel);
       ("kind", str entry.kind);
       ("text", str entry.text);
       ("from", str entry.from_);
       ("to", str entry.to_);
       ("taskId", str entry.task_id);
       ("claimRef", str entry.claim_ref);
       ("meta", entry.meta);
       ("createdAt", num entry.board_created_at);
     ]
    @ entry.board_extras)

let schedule_known = [ "id"; "atEpochMs"; "event"; "channel"; "fired"; "createdAt" ]

let schedule_of_json json =
  match (jstr "id" json, jint "atEpochMs" json) with
  | Some id, Some at_ms ->
      Some
        {
          id;
          at_ms;
          event = Option.value (jstr "event" json) ~default:"";
          channel =
            (match jstr "channel" json with
             | Some c -> c
             | None -> "swarm");
          fired = Option.value (jbool "fired" json) ~default:false;
          schedule_created_at =
            Option.value (jint "createdAt" json) ~default:0;
          schedule_extras = extras_of schedule_known json;
        }
  | _ -> None

let schedule_to_json (sched : schedule) =
  Json.Object
    ([
       ("id", str sched.id);
       ("atEpochMs", num sched.at_ms);
       ("event", str sched.event);
       ("channel", str sched.channel);
       ("fired", Json.Bool sched.fired);
       ("createdAt", num sched.schedule_created_at);
     ]
    @ sched.schedule_extras)

let state_known =
  [
    "version";
    "config";
    "workers";
    "retiredNames";
    "board";
    "schedules";
    "nextSeq";
    "nextWorker";
    "nextSchedule";
    "lastQuota";
    "quotaCheckedAt";
    "ledger";
    "interfaces";
    "rounds";
  ]

let state_of_json json =
  let workers =
    Option.value (jarr "workers" json) ~default:[]
    |> List.filter_map worker_of_json
  in
  let board =
    Option.value (jarr "board" json) ~default:[]
    |> List.filter_map board_of_json
  in
  let max_seq =
    List.fold_left (fun acc entry -> max acc entry.seq) 0 board
  in
  {
    config =
      config_of_json
        (Option.value (jobj "config" json) ~default:(Json.Object []));
    workers;
    retired_names =
      (Option.value (jarr "retiredNames" json) ~default:[]
      |> List.filter_map Json.as_string);
    board;
    schedules =
      Option.value (jarr "schedules" json) ~default:[]
      |> List.filter_map schedule_of_json;
    next_seq =
      max (max_seq + 1)
        (Option.value (jint "nextSeq" json) ~default:1);
    next_worker =
      max 1 (Option.value (jint "nextWorker" json) ~default:1);
    next_schedule =
      max 1 (Option.value (jint "nextSchedule" json) ~default:1);
    last_quota = Json.find "lastQuota" json;
    quota_checked_at = jint "quotaCheckedAt" json;
    ledger = Option.value (jarr "ledger" json) ~default:[];
    interfaces = Option.value (jarr "interfaces" json) ~default:[];
    rounds = Option.value (jarr "rounds" json) ~default:[];
    state_extras = extras_of state_known json;
  }

let state_to_json (st : state) =
  Json.Object
    ([
       ("version", num 1);
       ("config", config_to_json st.config);
       ("workers", Json.Array (List.map (worker_to_json ~cfg:st.config) st.workers));
       ( "retiredNames",
         Json.Array (List.map (fun name -> Json.String name) st.retired_names)
       );
       ("board", Json.Array (List.map board_to_json st.board));
       ("schedules", Json.Array (List.map schedule_to_json st.schedules));
       ("nextSeq", num st.next_seq);
       ("nextWorker", num st.next_worker);
       ("nextSchedule", num st.next_schedule);
       ( "lastQuota",
         match st.last_quota with Some value -> value | None -> Json.Null );
       ("quotaCheckedAt", opt_num st.quota_checked_at);
       ("ledger", Json.Array st.ledger);
       ("interfaces", Json.Array st.interfaces);
       ("rounds", Json.Array st.rounds);
     ]
    @ st.state_extras)

let load_state () =
  let path = state_path () in
  match read_file_opt path with
  | None ->
      if Sys.file_exists path then
        fail "swarm: cannot read state file %s" path
      else empty_state ()
  | Some text -> (
      if String.trim text = "" then empty_state ()
      else
        match Json.parse text with
        | Ok (Json.Object _ as json) -> state_of_json json
        | Ok _ ->
            fail
              "swarm: state file %s is not a JSON object; refusing to \
               overwrite it"
              path
        | Error error ->
            fail
              "swarm: state file %s is corrupt (%s); refusing to \
               overwrite it"
              path (Json.error_to_string error))

let save_state st =
  let path = state_path () in
  mkdir_p (Filename.dirname path);
  let tmp =
    Printf.sprintf "%s.tmp.%d" path (Unix.getpid ())
  in
  try
    let oc = open_out_bin tmp in
    output_string oc (Json.to_string_pretty (state_to_json st));
    output_string oc "\n";
    close_out oc;
    Unix.rename tmp path
  with exn ->
    (try Sys.remove tmp with _ -> ());
    fail "swarm: cannot save state %s: %s" path (Printexc.to_string exn)

(* Short load-modify-save transaction. Long work (git,
   spawn, waiting) happens outside; only state mutation
   happens inside. [f] returns (result, dirty). *)
let state_mutex = Mutex.create ()

let with_state f =
  Mutex.lock state_mutex;
  (* The cross-process lock is not optional: if the lock
     file cannot be opened/locked, fail before touching
     state instead of degrading to an unlocked
     load-modify-save that can lose the panel's (or
     another server's) updates (audit P1-2). *)
  let lock_result =
    try
      mkdir_p (Filename.dirname (state_path ()));
      let fd =
        Unix.openfile (state_path () ^ ".lock")
          [ Unix.O_CREAT; Unix.O_RDWR ]
          0o644
      in
      (try Unix.lockf fd Unix.F_LOCK 0
       with exn ->
         (try Unix.close fd with _ -> ());
         raise exn);
      Ok fd
    with exn ->
      Error
        (Printf.sprintf
           "swarm: cannot lock state file %s.lock (%s); refusing             to read/write state unlocked"
           (state_path ()) (Printexc.to_string exn))
  in
  match lock_result with
  | Error message ->
      Mutex.unlock state_mutex;
      Error message
  | Ok lock_fd ->
      let release () =
        (* NB: [try .. with _ -> (); next] parses [next] into
           the handler, so close must be sequenced outside
           the try or the lock fd leaks per transaction
           (audit 2026-12-26: +3 FD per pool.list). *)
        (try Unix.lockf lock_fd Unix.F_ULOCK 0 with _ -> ());
        (try Unix.close lock_fd with _ -> ());
        Mutex.unlock state_mutex
      in
      (try
         let st = load_state () in
         let result, dirty = f st in
         if dirty then save_state st;
         release ();
         Ok result
       with
       | Swarm_error message ->
           release ();
           Error message
       | exn ->
           release ();
           Error ("swarm: " ^ Printexc.to_string exn))

let transact f =
  match with_state f with
  | Ok result -> result
  | Error message -> raise (Swarm_error message)

let find_worker st name =
  List.find_opt (fun (w : worker) -> w.name = name) st.workers

(* A pending-pool placeholder (pool was full at dispatch:
   queued with its full creation input, no worktree yet)
   does not consume a pool slot -- it is waiting for one. *)
let is_pending_pool (w : worker) =
  w.state = "queued" && w.isolation = "pending-pool"

let active_count st =
  List.length
    (List.filter
       (fun (w : worker) -> w.state <> "retired" && not (is_pending_pool w))
       st.workers)

let pool_cap st = max st.config.max_workers st.config.threads

let touch (w : worker) = w.updated_at <- now_ms ()

let append_board st ~channel ~kind ~text ~from_ ~to_ ~task_id ~claim_ref
    ~meta =
  let entry =
    {
      seq = st.next_seq;
      channel;
      kind;
      text;
      from_;
      to_;
      task_id;
      claim_ref;
      meta;
      board_created_at = now_ms ();
      board_extras = [];
    }
  in
  st.next_seq <- st.next_seq + 1;
  (* Bounded board: the whole state file is rewritten on
     every post, so an unbounded board makes board.post /
     board.list slower forever. Keep the newest 2000
     entries; seq stays monotonic across the trim. *)
  let board = st.board @ [ entry ] in
  let len = List.length board in
  st.board <-
    (if len <= 2000 then board
     else List.filteri (fun index _ -> index >= len - 2000) board);
  entry

(* ---------- model allocation (explicit rules, no black box) ---------- *)

(* Rules, in order (also returned by config/status so the
   panel can show exactly which rule fired):
   1. explicit per-worker/task model        -> "explicit"
   2. explicit cost tier with a configured
      tier model                             -> "tier:<tier>"
      (explicit tier unconfigured falls through
       to the role default, rule says so)
   3. automatic tier suggestion, ONLY when
      the quota of the tier model's own provider
      is known "ok" (per-provider, never a blanket
      aggregate over all providers): test/lint/
      format/rename/simple keywords -> cheap tier,
      complex/architecture/refactor/security
      keywords -> strong tier, when that tier
      model is configured                    -> "auto-tier:<tier>"
      Quota unknown/exhausted for that provider
      never auto-upgrades: the role default is used.
   4. task kind -> role model: plan ->
      coordinator, review -> reviewer,
      code/test -> worker. Kind is explicit
      when given, else keyword-inferred from
      the task text (review > test > plan >
      code), else derived from the role.
      Empty role model = opencode default
      (no --model passed), rule says so. *)
let allocation_rules =
  [
    "1. explicit per-worker/task model wins (rule: explicit, \
     modelSource: explicit; a model picked in the panel records \
     modelSource: panel and sticks the same way)";
    "2. explicit cost tier cheap/standard/strong maps to the configured \
     tier model (rule: tier:<tier>, modelSource: tier); unconfigured \
     tier falls back to the role default";
    "3. automatic tier suggestion only when the quota of the tier \
     model's own provider is known ok: \
     test/lint/format/rename/simple -> cheap, \
     complex/architecture/refactor/security -> strong (rule: \
     auto-tier:<tier>); that provider's quota unknown or exhausted \
     uses the role default, never an auto-upgrade";
    "4. task kind maps to role model: plan->coordinator, \
     review->reviewer, code/test->worker (rule: \
     kind:<kind>->role:<role>); kind is explicit, else \
     keyword-inferred (review > test > plan > code), else from role";
    "empty configured model = opencode default (no --model flag)";
  ]

let allocation_rules_json =
  Json.Array (List.map (fun rule -> Json.String rule) allocation_rules)

let lowercase = String.lowercase_ascii

let contains haystack needle =
  let hay = lowercase haystack in
  let needle = lowercase needle in
  let hay_len = String.length hay in
  let needle_len = String.length needle in
  if needle_len = 0 then true
  else if needle_len > hay_len then false
  else
    let rec go index =
      if index + needle_len > hay_len then false
      else if String.sub hay index needle_len = needle then true
      else go (index + 1)
    in
    go 0

let any_keyword text keywords =
  List.exists (fun keyword -> contains text keyword) keywords

let review_keywords =
  [ "review"; "audit"; "审查"; "评审"; "复查"; "code review" ]

let test_keywords =
  [ "test"; "测试"; "lint"; "format"; "格式化"; "rename"; "重命名" ]

let plan_keywords =
  [
    "plan";
    "design";
    "architect";
    "规划";
    "设计";
    "方案";
    "拆解";
  ]

let cheap_keywords =
  [ "test"; "lint"; "format"; "rename"; "simple"; "测试"; "格式化"; "简单" ]

let strong_keywords =
  [
    "complex";
    "architecture";
    "refactor";
    "security";
    "复杂";
    "架构";
    "重构";
    "安全";
  ]

let normalize_role = function
  | Some ("coordinator" | "worker" | "reviewer" as role) -> Some role
  | Some other ->
      fail
        "swarm: unknown role %S (expected coordinator, worker or reviewer)"
        other
  | None -> None

let normalize_kind = function
  | Some ("plan" | "review" | "code" | "test" | "transcribe" | "audit" as kind) ->
      Some kind
  | Some other ->
      fail
        "swarm: unknown task kind %S (expected plan, review, code, test, transcribe or audit)"
        other
  | None -> None

let normalize_tier = function
  | Some ("cheap" | "standard" | "strong" as tier) -> Some tier
  | Some other ->
      fail
        "swarm: unknown cost tier %S (expected cheap, standard or strong)"
        other
  | None -> None

let role_model (cfg : config) = function
  | "coordinator" -> cfg.coordinator_model
  | "reviewer" -> cfg.reviewer_model
  | _ -> cfg.worker_model

let tier_model (cfg : config) = function
  | "cheap" -> cfg.tier_cheap
  | "standard" -> cfg.tier_standard
  | "strong" -> cfg.tier_strong
  | _ -> ""

type allocation = {
  alloc_model : string;
  alloc_rule : string;
  alloc_source : string;
    (* explicit | panel | tier | auto -- see worker.model_source *)
  alloc_role : string;
  alloc_kind : string;
  alloc_tier : string;
  alloc_quota : string;
    (* quota status of the relevant model's provider:
       the auto-tier target when one was considered, else
       the chosen model's provider *)
}

(* [quota_for_model] answers the quota status for one
   model's provider ("ok" | "unknown" | "exhausted"); it
   is consulted per target model, never as one blanket
   aggregate across providers (audit P1). *)
let allocate (cfg : config) ~explicit_model ~tier ~role ~kind ~task_text
    ~quota_for_model =
  let quota_of model =
    match quota_for_model model with
    | "ok" | "unknown" | "exhausted" as value -> value
    | other ->
        fail
          "swarm: unknown quota state %S (expected ok, unknown or \
           exhausted)"
          other
  in
  let inferred_kind =
    if any_keyword task_text review_keywords then Some "review"
    else if any_keyword task_text test_keywords then Some "test"
    else if any_keyword task_text plan_keywords then Some "plan"
    else if String.trim task_text <> "" then Some "code"
    else None
  in
  let kind =
    match kind with
    | Some kind -> kind
    | None -> (
        match inferred_kind with
        | Some kind -> kind
        | None -> (
            match role with
            | Some "coordinator" -> "plan"
            | Some "reviewer" -> "review"
            | _ -> "code"))
  in
  let role =
    match role with
    | Some role -> role
    | None -> (
        match kind with
        | "plan" -> "coordinator"
        | "review" -> "reviewer"
        | _ -> "worker")
  in
  let role_default_rule prefix =
    let base =
      Printf.sprintf "%skind:%s->role:%s" prefix kind role
    in
    if role_model cfg role = "" then base ^ " (opencode default)"
    else base
  in
  let quota_prefix = function
    | "unknown" -> "quota-unknown:role-default:"
    | "exhausted" -> "quota-exhausted:role-default:"
    | _ -> ""
  in
  let model, rule, source, tier_used, quota =
    match explicit_model with
    | Some model ->
        ( model,
          "explicit",
          "explicit",
          Option.value tier ~default:"",
          quota_of model )
    | None -> (
        match tier with
        | Some tier when tier_model cfg tier <> "" ->
            let model = tier_model cfg tier in
            (model, "tier:" ^ tier, "tier", tier, quota_of model)
        | Some tier ->
            let model = role_model cfg role in
            ( model,
              role_default_rule
                (Printf.sprintf "tier:%s-unconfigured:" tier),
              "tier",
              tier,
              quota_of model )
        | None ->
            let auto_tier =
              if any_keyword task_text strong_keywords then Some "strong"
              else if any_keyword task_text cheap_keywords then
                Some "cheap"
              else None
            in
            match auto_tier with
            | Some tier when tier_model cfg tier <> "" ->
                (* Judge the quota of the model we would
                   upgrade TO, by its own provider only. *)
                let target = tier_model cfg tier in
                let quota = quota_of target in
                if quota = "ok" then
                  (target, "auto-tier:" ^ tier, "auto", tier, quota)
                else
                  ( role_model cfg role,
                    role_default_rule (quota_prefix quota),
                    "auto",
                    "",
                    quota )
            | _ ->
                let model = role_model cfg role in
                let quota = quota_of model in
                ( model,
                  role_default_rule (quota_prefix quota),
                  "auto",
                  "",
                  quota ))
  in
  {
    alloc_model = model;
    alloc_rule = rule;
    alloc_source = source;
    alloc_role = role;
    alloc_kind = kind;
    alloc_tier = tier_used;
    alloc_quota = quota;
  }

let allocation_json (alloc : allocation) =
  Json.Object
    [
      ("model", str alloc.alloc_model);
      ("modelRule", str alloc.alloc_rule);
      (* "rule" alias: the panel history reader and older
         panel-written entries use this key *)
      ("rule", str alloc.alloc_rule);
      ("modelSource", str alloc.alloc_source);
      ("role", str alloc.alloc_role);
      ("taskKind", str alloc.alloc_kind);
      ("tier", str alloc.alloc_tier);
      ("quota", str alloc.alloc_quota);
      ("at", num (now_ms ()));
    ]

let apply_allocation (w : worker) (alloc : allocation) =
  w.role <- alloc.alloc_role;
  w.model <- alloc.alloc_model;
  w.model_rule <- alloc.alloc_rule;
  w.model_source <- alloc.alloc_source;
  w.tier <- alloc.alloc_tier;
  w.task_kind <- alloc.alloc_kind;
  w.allocations <- w.allocations @ [ allocation_json alloc ];
  touch w

(* ---------- subprocess / git ---------- *)

(* Null device spelling is platform-specific: opening
   "/dev/null" on native Windows fails, which turned every
   captured git command (and worker spawn) into a 127. *)
let devnull_path = if Sys.os_type = "Win32" then "NUL" else "/dev/null"

(* Run to completion capturing combined output (tail-capped).
   No shell: argv is exact. *)
let run_capture prog args =
  let read_fd, write_fd = Unix.pipe () in
  try
    Unix.set_close_on_exec read_fd;
    (* stdin is the plugin protocol pipe: a git hook /
       credential prompt reading it would steal host frames
       or block the land -- captured commands get /dev/null *)
    let null_fd = Unix.openfile devnull_path [ Unix.O_RDONLY ] 0 in
    let pid =
      try
        Unix.create_process_env prog (Array.of_list (prog :: args))
          (let forced = [ "GIT_TERMINAL_PROMPT"; "GCM_INTERACTIVE" ] in
           Array.of_list
             ((Unix.environment () |> Array.to_list
               |> List.filter (fun entry ->
                      match String.index_opt entry '=' with
                      | Some i ->
                          not (List.mem (String.sub entry 0 i) forced)
                      | None -> true))
              @ [ "GIT_TERMINAL_PROMPT=0"; "GCM_INTERACTIVE=never" ]))
          null_fd write_fd write_fd
      with exn ->
        (try Unix.close write_fd with _ -> ());
        (try Unix.close null_fd with _ -> ());
        raise exn
    in
    Unix.close null_fd;
    Unix.close write_fd;
    let buf = Buffer.create 4096 in
    let chunk = Bytes.create 8192 in
    let rec drain () =
      match Unix.read read_fd chunk 0 8192 with
      | 0 -> ()
      | got ->
          Buffer.add_subbytes buf chunk 0 got;
          if Buffer.length buf > 262144 then begin
            let text = Buffer.contents buf in
            Buffer.clear buf;
            Buffer.add_string buf
              (String.sub text (String.length text - 65536) 65536)
          end;
          drain ()
      | exception Unix.Unix_error (Unix.EINTR, _, _) -> drain ()
    in
    drain ();
    Unix.close read_fd;
    let _, status = Unix.waitpid [] pid in
    let code =
      match status with
      | Unix.WEXITED code -> code
      | Unix.WSIGNALED signal -> 128 + signal
      | Unix.WSTOPPED signal -> 128 + signal
    in
    (code, String.trim (Buffer.contents buf))
  with Unix.Unix_error (error, _, _) ->
    (try Unix.close read_fd with _ -> ());
    (127, Printf.sprintf "%s: %s" prog (Unix.error_message error))

let git_bin () = Option.value (env "GIT_BIN") ~default:"git"

let git_toplevel dir =
  let code, output =
    run_capture (git_bin ()) [ "-C"; dir; "rev-parse"; "--show-toplevel" ]
  in
  if code = 0 && output <> "" then Ok output
  else
    Error
      (Printf.sprintf
         "swarm: %s is not inside a git repository (git rev-parse \
          failed: %s); worktree isolation needs a git repo, or pass \
          worktree:false to run in the directory directly"
         dir
         (if output = "" then "no output" else output))

(* Auto git init (user 2026-12-26): a non-git directory is
   turned into a git repo so workers get real worktree
   isolation; only a system without git degrades to
   degraded-shared. Semantics, explicit:
   - [git init -b main] in the directory itself (fallback
     plain [git init] on old git);
   - a default .gitignore is created ONLY if absent
     (.env*, node_modules, .DS_Store, __pycache__, .venv),
     so secrets are not swept into the initial commit;
   - an initial commit includes the existing files
     (respecting .gitignore) so worker worktrees actually
     contain the project and nothing is lost; empty dirs
     get an --allow-empty initial commit (worktree add
     needs a HEAD). Identity is pinned swarm@localhost
     for this commit only, hooks bypassed (--no-verify)
     so a fresh repo cannot wedge the wave;
   - an existing repo with no commits yet (unborn HEAD)
     gets the same initial commit;
   - auto-init is refused for the filesystem root and the
     user's HOME itself (committing all of HOME would be
     destructive); those degrade / error explicitly.
   Serialized by a mutex: a 5-worker wave racing to init
   the same directory inits once. *)
let git_available () =
  let bin = git_bin () in
  let executable path =
    try
      Unix.access path [ Unix.X_OK ];
      true
    with _ -> false
  in
  if contains bin "/" || contains bin "\\" then executable bin
  else
    match env "PATH" with
    | None -> false
    | Some path ->
        String.split_on_char
          (if Sys.os_type = "Win32" then ';' else ':')
          path
        |> List.exists (fun dir ->
               executable (Filename.concat dir bin)
               || executable (Filename.concat dir (bin ^ ".exe")))

let git_init_mutex = Mutex.create ()

let default_gitignore =
  "# created by swarm auto git init\n\
   .env\n\
   .env.*\n\
   !.env.example\n\
   *.pem\n\
   *.key\n\
   *.p12\n\
   *.pfx\n\
   id_rsa*\n\
   id_dsa*\n\
   id_ecdsa*\n\
   id_ed25519*\n\
   !*.pub\n\
   credentials*\n\
   .git-credentials\n\
   .netrc\n\
   .ssh/\n\
   .aws/\n\
   .gnupg/\n\
   node_modules/\n\
   .DS_Store\n\
   __pycache__/\n\
   *.pyc\n\
   .venv/\n"

(* Canonical form for the root/HOME auto-init guard:
   realpath when the path exists (resolves symlinks,
   ".", "..", trailing slash), lexical normalization
   otherwise. Comparing the raw spelling let "HOME/",
   "HOME/.", "HOME/sub/.." and a symlink to HOME sail
   past the guard and auto-init all of HOME (audit
   P1-1). *)
let canonical_path path =
  let absolute =
    if Filename.is_relative path then Filename.concat (Sys.getcwd ()) path
    else path
  in
  match (try Some (Unix.realpath absolute) with _ -> None) with
  | Some real -> real
  | None ->
      let path =
        if Sys.os_type = "Win32" then
          String.map (fun c -> if c = '\\' then '/' else c) absolute
        else absolute
      in
      let parts =
        List.fold_left
          (fun acc part ->
            match part with
            | "" | "." -> acc
            | ".." -> (match acc with [] -> [] | _ :: rest -> rest)
            | part -> part :: acc)
          [] (String.split_on_char '/' path)
        |> List.rev
      in
      "/" ^ String.concat "/" parts

let is_root_or_home dir =
  let canonical = canonical_path dir in
  (* Windows roots canonicalize to a drive root spelling
     (realpath) or "/C:" (lexical fallback), a UNC share
     root to "//server/share": none equals "/", so the
     guard let auto-init loose on a whole drive/share. *)
  let is_drive_root =
    let len = String.length canonical in
    let drive_at i =
      i + 1 < len && canonical.[i + 1] = ':'
      && ((canonical.[i] >= 'A' && canonical.[i] <= 'Z')
         || (canonical.[i] >= 'a' && canonical.[i] <= 'z'))
    in
    (len = 2 && drive_at 0)
    || (len = 3 && drive_at 0
        && (canonical.[2] = '/' || canonical.[2] = '\\'))
    || (len = 3 && canonical.[0] = '/' && drive_at 1)
  in
  let is_unc_share_root =
    String.starts_with ~prefix:"//" canonical
    &&
    match
      String.split_on_char '/' canonical
      |> List.filter (fun part -> part <> "")
    with
    | [ _server; _share ] -> true
    | _ -> false
  in
  canonical = "/" || canonical = Filename.dir_sep || is_drive_root
  || is_unc_share_root
  ||
  match
    match env "HOME" with
    | Some home -> Some home
    | None -> env "USERPROFILE"
  with
  | Some home -> canonical = canonical_path home
  | None -> false

(* Files an auto-commit must never sweep in, whatever
   .gitignore says (an existing .gitignore that does not
   ignore them was enough to commit .env/id_rsa into the
   auto initial commit, audit P1-1). Public keys and
   .env templates are fine. *)
let sensitive_path rel =
  let parts =
    String.split_on_char '/' rel
    |> List.map lowercase
    |> List.filter (fun part -> part <> "")
  in
  let base = match List.rev parts with [] -> "" | base :: _ -> base in
  let starts prefix =
    String.length base >= String.length prefix
    && String.sub base 0 (String.length prefix) = prefix
  in
  let ends suffix =
    String.length base >= String.length suffix
    && String.sub base
         (String.length base - String.length suffix)
         (String.length suffix)
       = suffix
  in
  List.exists (fun part -> List.mem part [ ".ssh"; ".aws"; ".gnupg" ]) parts
  || base = ".netrc" || base = ".git-credentials"
  || (starts ".env"
      && not
           (List.mem base
              [ ".env.example"; ".env.sample"; ".env.template"; ".env.dist" ]))
  || List.exists ends [ ".pem"; ".key"; ".p12"; ".pfx"; ".ppk"; ".keystore" ]
  || ((starts "id_rsa" || starts "id_dsa" || starts "id_ecdsa"
       || starts "id_ed25519")
      && not (ends ".pub"))
  || starts "credentials"

(* Sensitive files currently staged in [dir]. The full
   staged list is tail-capped by run_capture, so a huge
   index falls back to a pathspec query (small output)
   rather than letting a secret hide past the cap. *)
let staged_sensitive dir =
  let split_z output =
    String.split_on_char '\000' output
    |> List.map String.trim
    |> List.filter (fun name -> name <> "")
  in
  let code, output =
    run_capture (git_bin ())
      [ "-C"; dir; "diff"; "--cached"; "--name-only"; "-z" ]
  in
  if code <> 0 then
    fail "swarm: git diff --cached failed in %s: %s" dir output;
  if String.length output < 60000 then
    List.filter sensitive_path (split_z output)
  else
    let patterns =
      [
        ":(glob)**/.env";
        ":(glob)**/.env.*";
        ":(glob)**/*.pem";
        ":(glob)**/*.key";
        ":(glob)**/*.p12";
        ":(glob)**/*.pfx";
        ":(glob)**/*.ppk";
        ":(glob)**/*.keystore";
        ":(glob)**/id_rsa*";
        ":(glob)**/id_dsa*";
        ":(glob)**/id_ecdsa*";
        ":(glob)**/id_ed25519*";
        ":(glob)**/credentials*";
        ":(glob)**/.netrc";
        ":(glob)**/.git-credentials";
        ":(glob).ssh/**";
        ":(glob)**/.ssh/**";
        ":(glob).aws/**";
        ":(glob)**/.aws/**";
        ":(glob).gnupg/**";
        ":(glob)**/.gnupg/**";
      ]
    in
    let code, output =
      run_capture (git_bin ())
        ([ "-C"; dir; "diff"; "--cached"; "--name-only"; "-z"; "--" ]
        @ patterns)
    in
    if code <> 0 then
      fail "swarm: git diff --cached failed in %s: %s" dir output;
    List.filter sensitive_path (split_z output)

(* Refuse an auto-commit that would include sensitive
   files: unstage them (worktree untouched) and say
   exactly which, so the user can gitignore/remove them
   and retry. Never silently commit, never silently
   drop them from an otherwise-successful commit. *)
let refuse_staged_sensitive dir =
  match staged_sensitive dir with
  | [] -> ()
  | files ->
      ignore
        (run_capture (git_bin ())
           ([ "-C"; dir; "reset"; "-q"; "--" ] @ files));
      fail
        "swarm: refusing to auto-commit sensitive file(s) in %s: %s          (unstaged, left in place; add them to .gitignore or remove          them, then retry)"
        dir (String.concat ", " files)

let swarm_initial_commit dir =
  let gitignore = Filename.concat dir ".gitignore" in
  if not (Sys.file_exists gitignore) then begin
    let oc = open_out_bin gitignore in
    output_string oc default_gitignore;
    close_out oc
  end;
  let code, output = run_capture (git_bin ()) [ "-C"; dir; "add"; "-A" ] in
  if code <> 0 then
    fail "swarm: auto git init: git add failed in %s: %s" dir output;
  refuse_staged_sensitive dir;
  let code, output =
    run_capture (git_bin ())
      [
        "-C";
        dir;
        "-c";
        "user.name=swarm";
        "-c";
        "user.email=swarm@localhost";
        "commit";
        "--no-verify";
        "--allow-empty";
        "-m";
        "swarm: initial commit (auto git init)";
      ]
  in
  if code <> 0 then
    fail "swarm: auto git init: initial commit failed in %s: %s" dir output

let ensure_git_repo dir =
  if not (git_available ()) then
    Error
      (Printf.sprintf
         "swarm: git not found on this system (looked for %S); \
          worktree isolation needs git, or pass worktree:false to run \
          in the directory directly"
         (git_bin ()))
  else begin
    Mutex.lock git_init_mutex;
    Fun.protect
      ~finally:(fun () -> Mutex.unlock git_init_mutex)
      (fun () ->
        try
          mkdir_p dir;
          if not (Sys.is_directory dir) then
            Error (Printf.sprintf "swarm: %s is not a directory" dir)
          else
            (* canonical root/HOME check guards the two
               auto-commit paths below (fresh init and
               unborn-HEAD initial commit): trailing
               slash, ".", ".." and symlinks to HOME/root
               must not bypass it. An existing repo with
               a HEAD needs no auto-init and is fine. *)
            match git_toplevel dir with
            | Ok repo ->
                let code, _ =
                  run_capture (git_bin ())
                    [ "-C"; repo; "rev-parse"; "--verify"; "-q"; "HEAD" ]
                in
                if code = 0 then Ok (repo, false)
                else if is_root_or_home repo then
                  Error
                    (Printf.sprintf
                       "swarm: refusing to auto git init %s (root/HOME); \
                        pass a project directory or worktree:false"
                       (canonical_path repo))
                else begin
                  swarm_initial_commit repo;
                  Ok (repo, true)
                end
            | Error _ ->
                if is_root_or_home dir then
                  Error
                    (Printf.sprintf
                       "swarm: refusing to auto git init %s (root/HOME); \
                        pass a project directory or worktree:false"
                       (canonical_path dir))
                else begin
                  let code, output =
                    run_capture (git_bin ()) [ "init"; "-b"; "main"; dir ]
                  in
                  let code, output =
                    if code <> 0 then
                      run_capture (git_bin ()) [ "init"; dir ]
                    else (code, output)
                  in
                  if code <> 0 then
                    Error
                      (Printf.sprintf
                         "swarm: auto git init failed in %s: %s" dir output)
                  else begin
                    swarm_initial_commit dir;
                    match git_toplevel dir with
                    | Ok repo -> Ok (repo, true)
                    | Error message -> Error message
                  end
                end
        with Swarm_error message -> Error message)
  end

let validate_name name =
  let valid_char c =
    (c >= 'a' && c <= 'z')
    || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9')
    || c = '-' || c = '_' || c = '.'
  in
  (* the name becomes branch swarm/<name> and a worktree
     directory: a leading dot, "..", or a trailing dot/.lock
     is not a valid git ref component and only failed later
     inside git worktree add with a cryptic message *)
  if
    name = "" || name.[0] = '.'
    || contains name ".."
    || name.[String.length name - 1] = '.'
    || (String.length name > 5
       && String.sub name (String.length name - 5) 5 = ".lock")
    || not (String.for_all valid_char name)
  then
    fail
      "swarm: invalid worker name %S (allowed: letters, digits, '-', \
       '_', '.'; no leading dot, '..', or trailing dot/.lock)"
      name

let resolve_dir input context =
  (* blank aliases are absent, not the cwd: repo:"" silently
     creating the worker in the server's cwd (instead of the
     context directory) is the prompt_text blank-alias bug
     in path form *)
  let nonblank = function
    | Some dir when String.trim dir <> "" -> Some dir
    | _ -> None
  in
  match
    List.find_map
      (fun name -> nonblank (jstr name input))
      [ "repo"; "directory"; "workspace"; "cwd" ]
  with
  | Some dir -> dir
  | None -> (
      match nonblank (jstr "directory" context) with
      | Some dir -> dir
      | None -> Sys.getcwd ())

let opencode_bin () = Option.value (env "OPENCODE_BIN") ~default:"opencode"

let find_in_path prog =
  match env "PATH" with
  | None -> None
  | Some path ->
      String.split_on_char ':' path
      |> List.find_map (fun dir ->
             let candidate = Filename.concat dir prog in
             try
               Unix.access candidate [ Unix.X_OK ];
               Some candidate
             with _ -> None)

(* Spawn [opencode run] in the worker worktree. A tiny sh
   wrapper does the chdir (create_process has no cwd) and
   execs the real binary, so the recorded pid IS the
   worker. setsid (when available) puts it in its own
   process group so kill reaches its children too.
   OPENCODE_BIN may be a mock script in tests; it receives
   exactly the argv a real opencode would. *)
let spawn_worker ~name ~worktree ~log_path ~model ~agent ~prompt =
  mkdir_p (Filename.dirname log_path);
  rotate_log_if_needed log_path;
  let bin = opencode_bin () in
  let args =
    [ "run" ]
    @ (if model <> "" then [ "--model"; model ] else [])
    @ (if agent <> "" then [ "--agent"; agent ] else [])
    @ [ "--title"; "swarm-" ^ name; prompt ]
  in
  let environment =
    Unix.environment ()
    |> Array.to_list
    |> List.filter (fun entry ->
           not
             (contains entry "OPENCODE_SWARM_WORKER="
             && String.length entry >= 22
             && String.sub entry 0 22 = "OPENCODE_SWARM_WORKER="))
    |> fun entries ->
    Array.of_list
      (entries
      @ [
          "OPENCODE_SWARM_WORKER=" ^ name;
          "OPENCODE_SWARM_STATE=" ^ state_path ();
          "GIT_TERMINAL_PROMPT=0";
          "GCM_INTERACTIVE=never";
        ])
  in
  let log_fd =
    Unix.openfile log_path
      [ Unix.O_CREAT; Unix.O_WRONLY; Unix.O_APPEND ]
      0o644
  in
  let null_fd = Unix.openfile devnull_path [ Unix.O_RDONLY ] 0 in
  let script = "cd \"$1\" || exit 127; shift; exec \"$@\"" in
  let prog, argv =
    if Sys.file_exists "/bin/sh" then
      match find_in_path "setsid" with
      | Some setsid ->
          ( setsid,
            Array.of_list
              ([ setsid; "/bin/sh"; "-c"; script; "swarm-worker"; worktree; bin ]
              @ args) )
      | None ->
          ( "/bin/sh",
            Array.of_list
              ([ "/bin/sh"; "-c"; script; "swarm-worker"; worktree; bin ]
              @ args) )
    else (bin, Array.of_list (bin :: args))
  in
  let pid =
    try
      Unix.create_process_env prog argv environment null_fd log_fd log_fd
    with exn ->
      (try Unix.close log_fd with _ -> ());
      (try Unix.close null_fd with _ -> ());
      fail "swarm: cannot spawn worker %s (%s %s): %s" name bin
        (String.concat " " args)
        (Printexc.to_string exn)
  in
  Unix.close log_fd;
  Unix.close null_fd;
  pid

(* Refresh one worker from its pid/log. Returns true when
   state changed. Only the parent process can waitpid;
   from any other process a finished-but-unreaped worker
   still answers kill(pid,0) and reads as running until
   the server reaps it (the server scheduler does). *)
let host_session_enabled () =
  env "OPENCODE_SWARM_HOST_SESSION" <> Some "0"

(* call_host reads the plugin stdin: only the main loop (tool
   call) may use it. The scheduler thread refreshes pid
   workers only; host-session workers refresh on the next
   tool call / panel read through handle. Thread-local, not
   one global bool: handle runs on the server main loop, the
   panel's dialog_loading work thread (a cancelled write
   keeps running behind the next panel action) and the
   scheduler/promotion threads concurrently -- a global
   save/set/restore let one thread's tick suppress another
   thread's host refresh, restore "allowed" after its
   handle had ended, or re-enable host RPCs inside a tick
   holding the state lock. *)
let host_calls_allowed_table : (int, bool) Hashtbl.t = Hashtbl.create 8

let host_calls_allowed_mutex = Mutex.create ()

let host_calls_allowed () =
  Mutex.lock host_calls_allowed_mutex;
  let allowed =
    Option.value
      (Hashtbl.find_opt host_calls_allowed_table
         (Thread.id (Thread.self ())))
      ~default:false
  in
  Mutex.unlock host_calls_allowed_mutex;
  allowed

let set_host_calls_allowed allowed =
  Mutex.lock host_calls_allowed_mutex;
  (if allowed then
     Hashtbl.replace host_calls_allowed_table
       (Thread.id (Thread.self ()))
       true
   else
     Hashtbl.remove host_calls_allowed_table (Thread.id (Thread.self ())));
  Mutex.unlock host_calls_allowed_mutex

(* Board subscription: established at plugin load (inside the
   load request, where the host services reverse RPCs) so
   worker-done events arrive event-driven from the start --
   subscribing lazily on the first tool call meant a plugin
   restart with running workers missed completions until the
   coordinator happened to call again. Latched only on host
   success so a transient failure retries on the next tool
   call instead of silently never subscribing. *)
let board_subscribed = ref false

let ensure_board_subscription () =
  if not !board_subscribed then
    match
      (try
         Plugin_sdk.call_host "board.subscribe"
           (Json.Object [ ("channel", Json.String "swarm") ])
       with exn -> Error (Printexc.to_string exn))
    with
    | Ok _ -> board_subscribed := true
    | Error message
      when contains message "requires a plugin host caller" ->
        (* TUI part: no host identity to deliver board events
           to (the server part holds the subscription); do
           not retry the doomed RPC on every panel write. *)
        board_subscribed := true
    | Error _ -> ()

(* Empty completion (user 2027-01-01): a worker that
   settles done with no final text is NOT a delivery.
   Root causes seen in the wild: model empty reply,
   final part not persisted, resumed-session context
   loss, truncated tool result -- all surface here as
   done+empty output. Mark error/empty-delivery so it
   never counts as done, never auto-commits/lands, and
   tick auto-retries with an explicit final-text ask
   (cap 2). Non-empty settle clears the counter. *)
let settle_done (w : worker) =
  if String.trim w.output_tail = "" && not w.kill_requested then begin
    w.state <- "error";
    w.land_status <- "empty-delivery";
    w.delivery_status <- "empty";
    w.empty_retries <- w.empty_retries + 1
  end
  else begin
    w.state <- (if w.kill_requested then "killed" else "done");
    if w.state = "done" then begin
      w.delivery_status <- "delivered";
      w.empty_retries <- 0;
      if w.land_status = "empty-delivery" then w.land_status <- ""
    end
  end

let refresh_worker (w : worker) =
  if w.state <> "running" then false
  else if w.session_id <> "" && host_calls_allowed () then
    (* Host child session: status via generic session.status
       reverse RPC; output tail is the child's last assistant
       text. A host error keeps the worker running (transient)
       rather than inventing a terminal state. *)
    match
      (try
         Plugin_sdk.call_host "session.status"
           (Json.Object [ ("sessionID", str w.session_id) ])
       with exn -> Error (Printexc.to_string exn))
    with
    | Error _ -> false
    | Ok result -> (
        let output = Option.value (jstr "output" result) ~default:"" in
        (* same 4k tail bound as refresh_host_workers: storing
           the full last assistant text here bloated every
           state rewrite, and comparing the full text against
           the stored tail dirtied the state on every poll *)
        let tail = output_tail_of output in
        match jstr "state" result with
        | Some "done" ->
            w.exit_code <- Some 0;
            w.finished_at <- Some (now_ms ());
            if output <> "" then w.output_tail <- tail;
            settle_done w;
            touch w;
            true
        | Some "error" ->
            w.state <- (if w.kill_requested then "killed" else "error");
            w.finished_at <- Some (now_ms ());
            if output <> "" then w.output_tail <- tail;
            touch w;
            true
        | Some "idle" ->
            (* Host has no running job for this session and
               the session is not busy: the turn is over
               (completed before a host restart lost the job
               table, or settled without a worker-done
               event). Leaving it "running" here showed a
               finished task as running forever (audit R5).
               exitCode stays unknown, like the reaped-pid
               path; killRequested still wins. *)
            w.finished_at <- Some (now_ms ());
            if output <> "" then w.output_tail <- tail;
            settle_done w;
            touch w;
            true
        | _ ->
            if output <> "" && tail <> w.output_tail then begin
              w.output_tail <- tail;
              touch w;
              true
            end
            else false)
  else
    match w.pid with
    | None -> false
    | Some pid ->
        let finish state exit_code =
          w.exit_code <- exit_code;
          w.finished_at <- Some (now_ms ());
          w.output_tail <- tail_of_file w.log_path 4000;
          if state = "done" then settle_done w else w.state <- state;
          touch w;
          true
        in
        let signal_code signal =
          (* OCaml signal numbers are negative/portable *)
          128
          + (if signal = Sys.sigterm then 15
             else if signal = Sys.sigkill then 9
             else if signal = Sys.sigint then 2
             else if signal = Sys.sigabrt then 6
             else if signal = Sys.sigsegv then 11
             else abs signal)
        in
        (match Unix.waitpid [ Unix.WNOHANG ] pid with
         | 0, _ ->
             let tail = tail_of_file w.log_path 4000 in
             if tail <> w.output_tail then begin
               w.output_tail <- tail;
               touch w;
               true
             end
             else false
         | _, Unix.WEXITED 0 -> finish "done" (Some 0)
         | _, Unix.WEXITED code ->
             finish (if w.kill_requested then "killed" else "error")
               (Some code)
         | _, Unix.WSIGNALED signal ->
             finish
               (if w.kill_requested then "killed" else "error")
               (Some (signal_code signal))
         | _, Unix.WSTOPPED _ -> false
         | exception Unix.Unix_error (Unix.ECHILD, _, _) -> (
             (* not our child (server restarted / panel
                process): liveness only. A finished worker
                whose parent has not reaped it is a zombie
                and still answers kill(pid,0), so liveness
                alone showed it running forever (audit R5);
                /proc state Z settles it where available. *)
             let zombie =
               match
                 read_file_opt (Printf.sprintf "/proc/%d/stat" pid)
               with
               | Some text -> (
                   match String.rindex_opt text ')' with
                   | Some close ->
                       String.length text > close + 2
                       && text.[close + 2] = 'Z'
                   | None -> false)
               | None -> false
             in
             if zombie then finish "done" None
             else
               match Unix.kill pid 0 with
               | () -> false
               | exception Unix.Unix_error (Unix.ESRCH, _, _) ->
                   finish "done" None
               | exception _ -> false)
         | exception _ -> false)

(* A worker-done board entry for this worker's session is
   terminal evidence already in the state file: settle
   from it without a host round-trip. Covers the event
   arriving before start_run_now recorded the sessionID
   (fast worker, spawn/record race) and events received
   by another process sharing the state file -- both left
   a completed worker showing "running" (audit R5). *)
let settle_from_board st (w : worker) =
  if w.state <> "running" || w.session_id = "" then false
  else
    match
      List.find_opt
        (fun (entry : board_entry) ->
          entry.kind = "worker-done"
          && jstr "sessionID" entry.meta = Some w.session_id
          && (match jint "taskRunId" entry.meta with
              | Some run_id -> run_id = w.run_id
              | None -> true))
        st.board
    with
    | None -> false
    | Some entry ->
        let state =
          match jstr "state" entry.meta with
          | Some "done" -> "done"
          | Some _ -> "error"
          | None -> "done"
        in
        (match jstr "output" entry.meta with
         | Some output when output <> "" ->
             w.output_tail <- output_tail_of output
         | _ -> ());
        if state = "done" then settle_done w
        else w.state <- (if w.kill_requested then "killed" else state);
        if w.finished_at = None then
          w.finished_at <- Some entry.board_created_at;
        touch w;
        true

let refresh_all st =
  List.fold_left
    (fun dirty w -> settle_from_board st w || refresh_worker w || dirty)
    false st.workers

(* Local-only refresh: pid/log workers only, never a host
   reverse RPC. Read paths (pool.list, tick at the head of
   every tool call) must stay fast and must not hold the
   state lock across a host round-trip per running worker
   -- that, queued behind a synchronous parallel join on
   the single plugin host lock, is what made board.post /
   pool.list / board.list time out in real use. Host-session
   workers still settle via worker-done board events and
   explicit waits. *)
let refresh_all_local st =
  let saved = host_calls_allowed () in
  set_host_calls_allowed false;
  let dirty =
    try refresh_all st
    with exn ->
      set_host_calls_allowed saved;
      raise exn
  in
  set_host_calls_allowed saved;
  dirty

(* Host-session settle without holding the state lock
   across RPCs: snapshot running (name, session, run),
   ask session.status for each outside the lock, then
   apply under the lock if the record still matches.
   Read paths stay local-only (panel snapshot, tick);
   this runs where a stale "running" would block real
   work -- pool.list (coordinator poll), land of that
   worker, and queue promotion when the threads cap
   looks full. If the worker-done event was lost, the
   queue/land no longer stalls forever; the board entry
   appended here dedupes against the late event by
   session+run+state. No-op outside a tool call
   (host_calls_allowed false: scheduler/panel). *)
let refresh_host_workers ?only () =
  if host_calls_allowed () && host_session_enabled () then begin
    let targets =
      transact (fun st ->
          ( List.filter_map
              (fun (w : worker) ->
                if
                  w.state = "running" && w.session_id <> ""
                  && (match only with
                      | Some name -> w.name = name
                      | None -> true)
                then Some (w.name, w.session_id, w.run_id)
                else None)
              st.workers,
            false ))
    in
    List.iter
      (fun (name, session_id, run_id) ->
        match
          (try
             Plugin_sdk.call_host "session.status"
               (Json.Object [ ("sessionID", str session_id) ])
           with exn -> Error (Printexc.to_string exn))
        with
        | Error _ -> ()
        | Ok result -> (
            match jstr "state" result with
            | Some ("done" | "error" | "idle") as state_opt ->
                let state = Option.value state_opt ~default:"done" in
                let output =
                  Option.value (jstr "output" result) ~default:""
                in
                ignore
                  (with_state (fun st ->
                       match find_worker st name with
                       | Some w
                         when w.state = "running"
                              && w.session_id = session_id
                              && w.run_id = run_id ->
                           if output <> "" then
                             w.output_tail <- output_tail_of output;
                           if state = "error" then
                             w.state <-
                               (if w.kill_requested then "killed"
                                else "error")
                           else settle_done w;
                           (* match refresh_worker: a host done
                              is exit 0; idle/error/killed stay
                              unknown *)
                           if state = "done" && not w.kill_requested
                           then w.exit_code <- Some 0;
                           w.finished_at <- Some (now_ms ());
                           if output <> "" then
                             w.output_tail <- output_tail_of output;
                           touch w;
                           (* the host event may already have
                              appended this completion (its meta
                              carries sessionID but no
                              taskRunId): settle without a
                              second notification *)
                           if
                             not
                               (List.exists
                                  (fun (entry : board_entry) ->
                                    entry.kind = "worker-done"
                                    && jstr "sessionID" entry.meta
                                       = Some session_id
                                    && (match jint "taskRunId" entry.meta with
                                        | Some run -> run = run_id
                                        | None -> true))
                                  st.board)
                           then
                             ignore
                               (append_board st ~channel:"swarm"
                                  ~kind:"worker-done"
                                ~text:
                                  (Printf.sprintf "worker %s %s" name
                                     w.state)
                                ~from_:name ~to_:"coordinator"
                                ~task_id:"" ~claim_ref:""
                                ~meta:
                                  (Json.Object
                                     [
                                       ("worker", str name);
                                       ("sessionID", str session_id);
                                       ("state", str w.state);
                                       ("taskRunId", num run_id);
                                     ]));
                           ((), true)
                       | _ -> ((), false)))
            | _ -> ()))
      targets
  end

(* Panel snapshot read that NEVER blocks on the state lock:
   a transact elsewhere can hold lockf across a host RPC
   chain (5 running workers), and the panel then waited
   minutes behind it (user report 2026-12-26). save_state
   is tmp+rename atomic, so an unlocked read is a
   consistent snapshot; try the lock briefly first for
   freshness, else read unlocked and refresh locally in
   memory only (no save). *)
let read_snapshot_fast () =
  let try_locked () =
    try
      mkdir_p (Filename.dirname (state_path ()));
      let fd =
        Unix.openfile (state_path () ^ ".lock")
          [ Unix.O_CREAT; Unix.O_RDWR ] 0o644
      in
      (try
         Unix.lockf fd Unix.F_TLOCK 0;
         let st = load_state () in
         ignore (refresh_all_local st);
         (try Unix.lockf fd Unix.F_ULOCK 0 with _ -> ());
         (try Unix.close fd with _ -> ());
         Some st
       with exn ->
         (try Unix.close fd with _ -> ());
         raise exn)
    with _ -> None
  in
  match try_locked () with
  | Some st -> st
  | None ->
      let st = load_state () in
      ignore (refresh_all_local st);
      st

let signal_worker pid signal =
  (* pid<=1 from a hand-edited/stale state file: kill(-1)
     broadcasts to every process, kill(0) hits our own
     process group -- never signal those *)
  if pid <= 1 then ()
  else
    try Unix.kill (-pid) signal
  with _ -> ( try Unix.kill pid signal with _ -> ())

let sleep_ms ms = Unix.sleepf (float_of_int ms /. 1000.0)

(* ---------- pool create / run / kill ---------- *)

(* ---------- quota judgement (per provider) ---------- *)

(* One host quota entry [{providerID, used, limit, source}]
   -> "ok" | "unknown" | "exhausted". used/limit are
   floats (USD): compare as floats, never via jint or
   string order. Unknown stays unknown: a source:"unknown"
   entry, a usage-only entry with null numbers, or any
   missing/non-finite number is NOT ok (audit P1 -- these
   used to fall through to "ok" and auto-upgrade models).
   The one known-unlimited case mirrors cxu's own
   quota_exceeded semantics: source:"cxu" with an absent
   or negative limit is unlimited, and an absent used
   counts as 0 against a set limit. *)
let quota_status_of_entry item =
  let source = jstr "source" item in
  if source = Some "unknown" then "unknown"
  else
    match (jfloat "used" item, jfloat "limit" item) with
    | Some used, Some limit
      when Float.is_finite used && Float.is_finite limit ->
        if limit < 0.0 then
          if source = Some "cxu" then "ok" else "unknown"
        else if used >= limit then "exhausted"
        else "ok"
    | _, None when source = Some "cxu" -> "ok" (* unlimited *)
    | None, Some limit
      when source = Some "cxu" && Float.is_finite limit && limit >= 0.0 ->
        if 0.0 >= limit then "exhausted" else "ok"
    | _ -> "unknown"

(* Worst-of combine for duplicate entries of one provider:
   exhausted beats unknown beats ok; no entries = unknown. *)
let combine_quota_statuses = function
  | [] -> "unknown"
  | statuses ->
      if List.mem "exhausted" statuses then "exhausted"
      else if List.mem "unknown" statuses then "unknown"
      else "ok"

(* Informational summary over a whole report (panel /
   quota action headline). Allocation never uses this:
   it judges the target model's provider only. An empty
   report is unknown, not ok. *)
let quota_status_of_providers providers =
  combine_quota_statuses (List.map quota_status_of_entry providers)

(* Status for one provider id. Exact providerID match
   wins; otherwise the cxu sync naming is bridged both
   ways (quota ids are the bare cxu provider id, models
   use "cxu-<id>/..." -- the host quota.query filter
   accepts the same bridge). A provider absent from the
   report is unknown, whatever other providers say. *)
let quota_status_for_provider providers provider =
  let entries_matching matches =
    List.filter_map
      (fun item ->
        match jstr "providerID" item with
        | Some id when matches id -> Some (quota_status_of_entry item)
        | _ -> None)
      providers
  in
  match entries_matching (fun id -> id = provider) with
  | [] ->
      combine_quota_statuses
        (entries_matching (fun id ->
             "cxu-" ^ id = provider || id = "cxu-" ^ provider))
  | statuses -> combine_quota_statuses statuses

let provider_of_model model =
  match String.index_opt model '/' with
  | Some slash when slash > 0 && slash < String.length model - 1 ->
      Some (String.sub model 0 slash)
  | _ -> None

let quota_status_for_model providers model =
  match provider_of_model model with
  | Some provider -> quota_status_for_provider providers provider
  | None -> "unknown"

(* Stamp each entry with its judged status so the panel
   and tool callers see the same per-provider verdict
   allocation used. *)
let annotate_quota_entry item =
  match item with
  | Json.Object fields ->
      Json.Object
        (List.filter (fun (key, _) -> key <> "quotaStatus") fields
        @ [ ("quotaStatus", str (quota_status_of_entry item)) ])
  | other -> other

let quota_providers_of_state st =
  match st.last_quota with
  | Some json -> Option.value (jarr "providers" json) ~default:[]
  | None -> []

let allocation_of_input (cfg : config) st input ~task_text =
  (* An explicit quota/quotaState in the dispatch is the
     caller's assertion and applies as given; otherwise
     judge each candidate model by its own provider from
     the last quota report. A stored blanket quotaStatus
     from an old state file is never trusted on its own:
     without per-provider entries the answer is unknown. *)
  let quota_for_model =
    match jstr_any [ "quota"; "quotaState" ] input with
    | Some value -> fun _model -> value
    | None ->
        let providers = quota_providers_of_state st in
        fun model -> quota_status_for_model providers model
  in
  allocate cfg
    ~explicit_model:(jstr_present "model" input)
    ~tier:(normalize_tier (jstr "tier" input))
    ~role:(normalize_role (jstr "role" input))
    ~kind:
      (normalize_kind (jstr_any [ "kind"; "taskKind" ] input))
    ~task_text ~quota_for_model

(* Retired names stay burned (stale board signals must not
   address a new worker), but asking for one is no longer
   an error: the new worker auto-increments foo -> foo-2
   -> foo-3 (skipping live and retired names; an explicit
   foo-2 ask continues at foo-3). requestedName records
   the ask so the coordinator sees the rename. *)
let fresh_name_for st requested =
  (* Generation semantics (2027-01-01): a retired name is
     reused as-is with generation+1 (create_worker drops
     the retired record); only a live same-name worker
     forces the foo-2 increment. Identity is decoupled
     from batch. *)
  let taken candidate =
    match find_worker st candidate with
    | Some w -> w.state <> "retired"
    | None -> false
  in
  if not (taken requested) then requested
  else
    let base, start =
      match String.rindex_opt requested '-' with
      | Some i when i > 0 && i + 1 < String.length requested -> (
          let suffix =
            String.sub requested (i + 1)
              (String.length requested - i - 1)
          in
          match int_of_string_opt suffix with
          (* cap the numeric suffix: an absurd retired name
             like foo-4611686018427387903 would overflow
             n+1 into a negative/garbage candidate *)
          | Some n when n >= 2 && n < 1_000_000_000 ->
              (String.sub requested 0 i, n + 1)
          | _ -> (requested, 2))
      | _ -> (requested, 2)
    in
    let rec go n =
      let candidate = Printf.sprintf "%s-%d" base n in
      if taken candidate then go (n + 1) else candidate
    in
    go start

(* Absolute + lexically normalized ("." / ".." folded):
   stored repo/worktree strings are compared for equality
   (worktree = repo guards removal), so "/a/b/../c" and
   "/a/c" naming one directory must not read as two.
   Windows spellings fold the same way: backslashes, a
   drive prefix (C:\a\..\b, drive-relative C:b, root-
   relative \b) and UNC (\\server\share\..\b) -- without
   this the equality guards and the precheck simulation
   key silently split one repo into two on Win32. *)
let absolutize_path path =
  let is_win = Sys.os_type = "Win32" in
  let slashes text =
    if is_win then String.map (fun c -> if c = '\\' then '/' else c) text
    else text
  in
  let cwd = slashes (Sys.getcwd ()) in
  let drive_of text =
    if
      is_win && String.length text >= 2 && text.[1] = ':'
      && ((text.[0] >= 'A' && text.[0] <= 'Z')
         || (text.[0] >= 'a' && text.[0] <= 'z'))
    then Some (String.make 1 (Char.uppercase_ascii text.[0]) ^ ":")
    else None
  in
  let unc_prefix text =
    if is_win && String.starts_with ~prefix:"//" text then
      match
        String.split_on_char '/' text
        |> List.filter (fun part -> part <> "")
      with
      | server :: share :: _ -> Some ("//" ^ server ^ "/" ^ share)
      | _ -> None
    else None
  in
  let path = slashes path in
  let prefix, rest =
    match drive_of path with
    | Some drive ->
        let rest = String.sub path 2 (String.length path - 2) in
        if String.starts_with ~prefix:"/" rest then (drive, rest)
        else if drive_of cwd = Some drive then
          (* drive-relative: relative to the cwd on that drive *)
          (drive, String.sub cwd 2 (String.length cwd - 2) ^ "/" ^ rest)
        else (drive, "/" ^ rest)
    | None ->
        if is_win && String.starts_with ~prefix:"//" path then
          (* UNC: //server/share is the root, ".." cannot
             pop above the share *)
          match
            String.split_on_char '/' path
            |> List.filter (fun part -> part <> "")
          with
          | server :: share :: parts ->
              ("//" ^ server ^ "/" ^ share, "/" ^ String.concat "/" parts)
          | _ -> ("", path)
        else if String.starts_with ~prefix:"/" path then
          (* root-relative on Windows keeps the cwd drive/share *)
          ( (match unc_prefix cwd with
             | Some prefix -> prefix
             | None -> Option.value (drive_of cwd) ~default:""),
            path )
        else
          let joined = cwd ^ "/" ^ path in
          (match (drive_of joined, unc_prefix joined) with
           | Some drive, _ ->
               (drive, String.sub joined 2 (String.length joined - 2))
           | None, Some prefix ->
               ( prefix,
                 String.sub joined (String.length prefix)
                   (String.length joined - String.length prefix) )
           | None, None -> ("", joined))
  in
  let parts =
    List.fold_left
      (fun acc part ->
        match part with
        | "" | "." -> acc
        | ".." -> ( match acc with [] -> [] | _ :: rest -> rest)
        | part -> part :: acc)
      [] (String.split_on_char '/' rest)
  in
  match List.rev parts with
  | [] ->
      (* UNC share root keeps no trailing slash, matching
         the spelling git returns for the repo itself --
         "//server/share/" vs "//server/share" split the
         worktree = repo equality guard in two *)
      if String.starts_with ~prefix:"//" prefix then prefix
      else prefix ^ "/"
  | parts -> prefix ^ "/" ^ String.concat "/" parts

(* Finish creating a reserved worker: resolve the repo,
   make the worktree, land idle. Shared by immediate
   creation and pending-pool promotion. Raises Swarm_error
   on worktree failure; the caller decides whether the
   reservation is dropped (immediate) or kept as an error
   record (queued dispatch must not vanish silently). *)
let finish_creation ?(revive = false) name input context =
  (* Absolutize at creation: a pending-pool dispatch is
     promoted later, possibly by another process with a
     different cwd, and a relative repo/worktree stored on
     the record would then resolve to a different (or
     nonexistent) directory at promotion/land time. *)
  let absolutize = absolutize_path in
  let dir = absolutize (resolve_dir input context) in
  let explicit_worktree_path =
    List.find_map
      (fun field ->
        match jstr field input with
        | Some path when String.trim path <> "" -> Some path
        | _ -> None)
      [ "worktreePath"; "worktreeDir" ]
  in
  let explicit_worktree =
    jbool "worktree" input = Some true
    || explicit_worktree_path <> None
    || (match Json.find "worktree" input with
        (* whitespace is blank, not a path named " " under
           the cwd -- same blank-alias rule as repo/baseRef *)
        | Some (Json.String path) -> String.trim path <> ""
        | _ -> false)
    || jstr "isolation" input = Some "worktree"
  in
  let want_worktree =
    match jbool "worktree" input with
    | Some value -> value
    | None -> (
        match jstr "isolation" input with
        | Some "none" -> false
        | _ -> true)
  in
  let repo, worktree, branch, base_ref, isolation =
    if not want_worktree then (dir, dir, "", "", "shared")
    else
      match ensure_git_repo dir with
      | Error message when not explicit_worktree ->
          ignore message;
          (dir, dir, "", "", "degraded-shared")
      | Error message -> raise (Swarm_error message)
      | Ok (repo, auto_init) ->
      let worktree =
        match explicit_worktree_path with
        | Some path -> absolutize path
        | None -> (
            match Json.find "worktree" input with
            | Some (Json.String path) when String.trim path <> "" ->
                absolutize path
            | _ ->
                Filename.concat
                  (Filename.concat (Filename.dirname repo)
                     (Filename.basename repo ^ "-swarm"))
                  name)
      in
      let branch =
        (* blank branch is absent (default), like baseRef:
           " " only failed check-ref-format deep in creation *)
        match jstr "branch" input with
        | Some branch when String.trim branch <> "" -> branch
        | _ -> "swarm/" ^ name
      in
      let base =
        match
          List.find_map
            (fun field ->
              match jstr field input with
              | Some ref_ when String.trim ref_ <> "" ->
                  Some (String.trim ref_)
              | _ -> None)
            [ "baseRef"; "base" ]
        with
        | Some ref_ -> ref_
        | None -> "HEAD"
      in
      (* an explicit branch is passed to git as an argv
         word in several places (worktree add -b, merge,
         branch -d, rev-parse): a leading '-' reads as an
         option there, and an invalid ref only fails deep
         inside git -- refuse both up front *)
      if
        branch = "" || branch = "HEAD" || branch.[0] = '-'
        || fst
             (run_capture (git_bin ())
                [ "check-ref-format"; "refs/heads/" ^ branch ])
           <> 0
      then
        fail "swarm: invalid branch name %S for worker %S" branch name;
      if base <> "" && base.[0] = '-' then
        fail "swarm: invalid baseRef %S for worker %S" base name;
      mkdir_p (Filename.dirname worktree);
      (* generation reuse: same-name worker's worktree is
         still registered on the same branch -- reuse it *)
      let code, output =
        if Sys.file_exists (Filename.concat worktree ".git") then (0, "")
        else
          run_capture (git_bin ())
            [ "-C"; repo; "worktree"; "add"; "-b"; branch; worktree; base ]
      in
      (* Re-dispatch after a partial wave: the branch may
         already exist from the first attempt. Reuse it
         instead of failing the补派. *)
      let code, output =
        if code <> 0 && contains output "already exists" then
          run_capture (git_bin ())
            [ "-C"; repo; "worktree"; "add"; worktree; branch ]
        else (code, output)
      in
      if code <> 0 then
        fail
          "swarm: git worktree add failed for worker %S (branch %s, \
           path %s): %s"
          name branch worktree
          (if output = "" then "git produced no output" else output);
      ( repo,
        worktree,
        branch,
        base,
        if auto_init then "worktree-auto-init" else "worktree" )
  in
  transact (fun st ->
      match find_worker st name with
      | None -> fail "swarm: worker %S vanished during creation" name
      | Some w ->
          w.repo <- repo;
          w.worktree <- worktree;
          w.branch <- branch;
          w.base_ref <- base_ref;
          w.isolation <- isolation;
          (* A kill/retire that landed while the worktree was
             being created (seconds of git) must not be
             resurrected to idle -- and promotion must not
             then start the stored task on a dead worker.
             [revive] is pool.retry recreating a killed/error
             pending dispatch on purpose; retry clears the
             stale kill_requested before recreating, so a
             kill_requested seen here is a fresh kill during
             recreation and must win in revive too. Returns
             whether the worker landed idle. *)
          let landed_idle =
            if
              (not w.kill_requested)
              && (revive
                  && List.mem w.state [ "killed"; "error"; "creating" ]
                  || (not revive)
                     && (w.state = "creating"
                         || w.state = "queued"
                            && w.queued_input <> Json.Null))
            then begin
              w.state <- "idle";
              w.kill_requested <- false;
              w.queued_order <- 0;
              w.queued_input <- Json.Null;
              w.queued_parent_session_id <- "";
              true
            end
            else begin
              if
                w.kill_requested
                && List.mem w.state [ "creating"; "error" ]
              then w.state <- "killed";
              if List.mem w.state [ "killed"; "retired"; "error" ]
              then w.queued_order <- 0;
              false
            end
          in
          touch w;
          (landed_idle, true))

(* Create a pool member: reserve the name, make the
   worktree, land idle. A worktree failure removes the
   reservation (name not burned) and is an explicit
   error carrying git's output. Returns (worker name,
   pending_at_creation); the name auto-increments past
   retired/live names.

   Pool full is not an error either (unless queue:false):
   the dispatch queues as a pending-pool placeholder --
   state "queued", isolation "pending-pool", the full
   creation input persisted in queuedInput -- and is
   promoted (worktree created, task started) when a slot
   frees via retire / land auto-retire / config raise.
   The placeholder consumes no pool slot. *)
let create_worker input context =
  let task_text = Option.value (prompt_text input) ~default:"" in
  let name, pending =
    transact (fun st ->
        let requested =
          match jstr "name" input with
          | Some name -> name
          | None ->
              let rec fresh n =
                let candidate = Printf.sprintf "worker-%d" n in
                if
                  find_worker st candidate = None
                  && not (List.mem candidate st.retired_names)
                then candidate
                else fresh (n + 1)
              in
              let candidate = fresh st.next_worker in
              st.next_worker <- st.next_worker + 1;
              candidate
        in
        validate_name requested;
        (* A live same-name member is a real clash for
           pool.add (workflow dispatch reuses it before
           reaching here); a retired name increments. *)
        (match find_worker st requested with
         | Some w when w.state <> "retired" ->
             fail "swarm: worker %S already exists in the pool" requested
         | _ -> ());
        let generation =
          match find_worker st requested with
          | Some w when w.state = "retired" -> w.generation + 1
          | _ -> 1
        in
        if generation > 1 then begin
          st.workers <-
            List.filter
              (fun (w : worker) -> w.name <> requested)
              st.workers;
          st.retired_names <-
            List.filter (fun n -> n <> requested) st.retired_names
        end;
        let name = fresh_name_for st requested in
        validate_name name;
        let cap = pool_cap st in
        let pending = active_count st >= cap in
        if pending && jbool "queue" input = Some false then
          fail
            "swarm: pool is full (%d/%d workers); retire a worker, \
             raise maxWorkers via config, or drop queue:false to \
             queue the dispatch"
            (active_count st) cap;
        let alloc = allocation_of_input st.config st input ~task_text in
        let agent = Option.value (jstr_present "agent" input) ~default:"" in
        let queued_input =
          if not pending then Json.Null
          else
            match input with
            | Json.Object fields ->
                (* Absolutize every path field NOW, in the
                   dispatching process: promotion/retry may run
                   in another process with a different cwd, and
                   finish_creation absolutizing a stored
                   relative repo/worktreePath there resolves it
                   against the wrong directory (resolve_dir
                   also prefers a stored repo over directory,
                   so directory alone is not enough). *)
                let absolutize = absolutize_path in
                let fields =
                  List.filter_map
                    (fun (key, value) ->
                      if
                        List.mem key
                          [ "name"; "directory"; "sessionID" ]
                      then None
                      else if
                        List.mem key
                          [
                            "repo";
                            "workspace";
                            "cwd";
                            "worktreePath";
                            "worktreeDir";
                            "worktree";
                          ]
                      then
                        match value with
                        | Json.String path when String.trim path <> "" ->
                            Some (key, str (absolutize path))
                        | _ -> Some (key, value)
                      else Some (key, value))
                    fields
                in
                Json.Object
                  (fields
                  @ [
                      ("name", str name);
                      ( "directory",
                        str (absolutize (resolve_dir input context)) );
                    ]
                  @
                  match jstr "sessionID" context with
                  | Some id -> [ ("sessionID", str id) ]
                  | None -> [])
            | _ -> Json.Object [ ("name", str name) ]
        in
        let worker =
          {
            name;
            role = alloc.alloc_role;
            model = alloc.alloc_model;
            model_rule = alloc.alloc_rule;
            model_source = alloc.alloc_source;
            tier = alloc.alloc_tier;
            task_kind = alloc.alloc_kind;
            agent;
            state = (if pending then "queued" else "creating");
            pid = None;
            session_id = "";
            worktree = "";
            branch = "";
            base_ref = "";
            repo = "";
            task = task_text;
            output_tail = "";
            exit_code = None;
            log_path = Filename.concat (logs_dir ()) (name ^ ".log");
            created_at = now_ms ();
            updated_at = now_ms ();
            started_at = None;
            finished_at = None;
            kill_requested = false;
            allocations = [ allocation_json alloc ];
            isolation = (if pending then "pending-pool" else "");
            land_status = "";
            committed_sha = "";
            landed_sha = "";
            landed_target = "";
            queued_order =
              (if pending then begin
                 let order = st.next_seq in
                 st.next_seq <- st.next_seq + 1;
                 order
               end
               else 0);
            queued_input;
            coordinator_session_id =
              Option.value (jstr "sessionID" context) ~default:"";
            queued_parent_session_id =
              (if pending then
                 Option.value (jstr "sessionID" context) ~default:""
               else "");
            gate_review = empty_gate ();
            gate_test = empty_gate ();
            gate_acceptance = empty_gate ();
            interrupted = false;
            requested_name = (if name = requested then "" else requested);
            run_id = 0;
            module_name =
              Option.value (jstr_any [ "module"; "affinity" ] input)
                ~default:"";
            fixed_slot =
              Option.value (jint "fixedSlot" input) ~default:0;
            round_no = 0;
            files_scope = [];
            file_report = Json.Null;
            queued_at = 0;
            dispatch_at = 0;
            audit_status = "";
            audit_note = "";
            audit_at = 0;
            audit_run_id = 0;
            audit_sha = "";
            audit_ms = 0;
            empty_retries = 0;
            delivery_status = "";
            generation;
            ceremony = Option.value (jstr "ceremony" input) ~default:"";
            variant = Option.value (jstr "variant" input) ~default:"";
            resume_session_id = "";
            usage = Json.Null;
            worker_extras = [];
          }
        in
        st.workers <- st.workers @ [ worker ];
        ((name, pending), true))
  in
  (* pending is reported as decided at reservation time:
     re-checking is_pending_pool after creation races the
     scheduler promoting (and starting) the placeholder in
     between, and the caller would then start_run the same
     task a second time and fail "already running" *)
  if pending then (name, true)
  else
    match
      (try Ok (finish_creation name input context)
       with
       | Swarm_error message -> Error message
       | exn ->
           (* mkdir/git spawn failures are Unix_error, not
              Swarm_error: leaving the reservation behind
              stranded a "creating" worker holding a pool
              slot and the name forever *)
           Error ("swarm: " ^ Printexc.to_string exn))
    with
    | Error message ->
        ignore
          (with_state (fun st ->
               st.workers <-
                 List.filter (fun (w : worker) -> w.name <> name)
                   st.workers;
               ((), true)));
        raise (Swarm_error message)
    | Ok true -> (name, false)
    | Ok false ->
        (* killed/retired while creating: keep the record,
           surface it, and never let the caller start a task
           on the dead worker *)
        fail
          "swarm: worker %S was killed or retired during creation; \
           not started"
          name

let worker_snapshot name =
  transact (fun st ->
      let dirty = refresh_all_local st in
      match find_worker st name with
      | None -> fail "swarm: no worker named %S" name
      | Some w -> (worker_to_json ~cfg:st.config w, dirty))

(* Layering with the SA-VM tool (user 2026-12-26): swarm and
   sa_vm_run do not conflict, they nest. Multi-task parallel
   work is dispatched by swarm first; inside a worker,
   single-task reads/writes/commands prefer sa_vm_run when
   that tool is present (with replaceExec on, native shell
   is blocked anyway and the hook says so). The brief says
   this explicitly so worker behaviour does not depend on
   the coordinator remembering to write it, and workers do
   not dispatch nested swarm waves (enforced in [handle]). *)
let worker_brief prompt =
  if contains prompt "[swarm worker]" then prompt
  else
    prompt
    ^ "\n\n[swarm worker] You are one swarm worker in an \
       isolated worktree; the coordinator dispatched this \
       task, do not dispatch nested swarm waves or pool \
       members. For your own reads/writes/commands prefer \
       the sa_vm_run tool when it is available (batch with \
       its parallel array, concurrent by default); native \
       tools are the fallback when sa_vm_run is absent. Use \
       the swarm tool only to report progress \
       (workflow.log / board.post), claim, or review."

(* Apply a dispatch's allocation/agent fields to the
   worker record. Shared by immediate starts and queueing:
   a queued dispatch must record its model/agent at queue
   time, or promotion spawns with the pool's stale
   assignment (audit R4). *)
let files_of_input input =
  match jarr "files" input with
  | Some items -> List.filter_map Json.as_string items
  | None -> (
      match jarr "filesScope" input with
      | Some items -> List.filter_map Json.as_string items
      | None -> [])

let validate_files_scope cfg files =
  let files =
    List.map String.trim files |> List.filter (fun f -> f <> "")
    |> List.sort_uniq String.compare
  in
  List.iter
    (fun file ->
      if
        Filename.is_relative file = false
        || List.mem ".." (String.split_on_char '/' file)
      then
        fail
          "swarm: scoped file %S must be a repo-relative path without .."
          file)
    files;
  if cfg.task_file_limit > 0 && List.length files > cfg.task_file_limit
  then
    fail
      "swarm: task scope has %d files, over the per-round limit %d        (efficiency default: shrink the round or raise taskFileLimit        via config.set); split into smaller rounds on the fixed pool"
      (List.length files) cfg.task_file_limit;
  files

let apply_run_input st (w : worker) input task_prompt =
  (* Fixed assignments stick: explicit dispatch model,
     panel-picked model, and explicit tier. Judged by the
     structured model_source, never the model_rule display
     string (legacy "explicit (panel)" state is normalised
     to source "panel" at load). Otherwise the run's task
     text re-infers kind/role so a review task in a wave
     gets the reviewer model. *)
  let sticky =
    List.mem w.model_source [ "explicit"; "panel"; "tier" ]
  in
  let reallocates =
    List.exists
      (fun field -> Json.find field input <> None)
      [ "model"; "tier"; "role"; "kind"; "taskKind"; "quota"; "quotaState" ]
    || not sticky
  in
  if reallocates then
    apply_allocation w
      (allocation_of_input st.config st input ~task_text:task_prompt);
  (match jstr_any [ "module"; "affinity" ] input with
   | Some module_name -> w.module_name <- module_name
   | None -> ());
  let files = files_of_input input in
  if files <> [] then begin
    w.files_scope <- validate_files_scope st.config files;
    w.file_report <- Json.Null
  end;
  (* ceremony tiers: explicit ceremony wins; else small
     scoped task (<=2 files, not transcribe/audit kind) is
     light (no claim/review/audit ceremony), else full *)
  (match jstr "ceremony" input with
   | Some ("light" | "full" as ceremony) -> w.ceremony <- ceremony
   | Some other ->
       fail "swarm: ceremony %S must be light|full" other
   | None ->
       let kind =
         Option.value
           (jstr_any [ "kind"; "taskKind" ] input)
           ~default:w.task_kind
       in
       w.ceremony <-
         (if
            List.length w.files_scope > 0
            && List.length w.files_scope <= 2
            && not (List.mem kind [ "transcribe"; "audit"; "review" ])
          then "light"
          else "full"));
  (* variant floor: transcribe/audit work never below
     medium reasoning variant *)
  let kind_now =
    Option.value (jstr_any [ "kind"; "taskKind" ] input) ~default:w.task_kind
  in
  let requested_variant =
    Option.value (jstr "variant" input) ~default:w.variant
  in
  w.variant <-
    (if
       List.mem kind_now [ "transcribe"; "audit"; "review" ]
       && List.mem requested_variant [ ""; "low"; "minimal"; "none" ]
     then "medium"
     else requested_variant);
  match jstr_present "agent" input with
  | Some agent -> w.agent <- agent
  | None -> ()

(* A new dispatch on a reused worker starts a new run:
   bump the generation and clear the previous run's
   commit/land state, or land all:true (done + not
   landed) skips the new work forever because the old
   landStatus=landed and SHAs stuck (audit P1-4). *)
(* Land gates: review （需求审核） / test （独立测试） /
   acceptance （人工验收）, each optional in config. A new
   run resets required gates to pending; land refuses
   while a required gate is pending/failed (or never
   recorded, e.g. gate enabled after the worker finished)
   and names the blocking gates. *)
let gate_names = [ "review"; "test"; "acceptance" ]

let gate_of (w : worker) = function
  | "review" -> w.gate_review
  | "test" -> w.gate_test
  | _ -> w.gate_acceptance

let gate_required cfg = function
  | "review" -> cfg.require_review
  | "test" -> cfg.require_test
  | _ -> cfg.require_acceptance

(* New changes (a new run) clear any old approve: status
   returns to pending. The reviewer, round count and last
   evidence survive so the fix is re-reviewed by the same
   reviewer against the same feedback, and the loop cap
   keeps counting. *)
let reset_gates cfg (w : worker) =
  List.iter
    (fun name ->
      let g = gate_of w name in
      g.gate_status <- (if gate_required cfg name then "pending" else "");
      g.gate_run_id <- 0;
      g.gate_committed_sha <- "")
    gate_names

let blocking_gates ?current_sha cfg (w : worker) =
  List.filter_map
    (fun name ->
      if not (gate_required cfg name) then None
      else
        let g = gate_of w name in
        if g.gate_status <> "passed" then
          Some
            ( name,
              (if g.gate_status = "" then "pending" else g.gate_status),
              g.gate_note )
        else if g.gate_run_id <> 0 && g.gate_run_id <> w.run_id then
          (* approve was for an older run: new changes
             cleared it *)
          Some (name, "stale-approve", "approved run is not current run")
        else
          match current_sha with
          | Some sha
            when sha <> "" && g.gate_committed_sha <> sha ->
              Some
                ( name,
                  "stale-approve",
                  "new commits after approve; re-review required" )
          | _ -> None)
    gate_names

let gate_block_message name blocking =
  (* the blocked clause is localized (swarm.gate.blocked);
     the remediation stays explicit with the machine gate
     names/statuses the coordinator must act on *)
  Printf.sprintf
    "swarm: %S %s -- pass each with \
     pool.gate {name:%S,gate:\"review|test|acceptance\",status:\"passed\"} \
     (or the /swarm panel), or disable the gate in config"
    name
    (t
       ~values:
         [
           ( "gates",
             String.concat ", "
               (List.map
                  (fun (gate, status, note) ->
                    gate ^ "=" ^ status
                    ^ (if note = "" then "" else " (" ^ note ^ ")"))
                  blocking) );
         ]
       "swarm.gate.blocked")
    name

let begin_run cfg (w : worker) =
  w.run_id <- w.run_id + 1;
  w.round_no <- w.round_no + 1;
  w.dispatch_at <- now_ms ();
  if w.session_id <> "" then w.resume_session_id <- w.session_id;
  w.audit_status <- "";
  w.audit_note <- "";
  w.audit_run_id <- 0;
  w.audit_sha <- "";
  if w.delivery_status <> "empty" then w.delivery_status <- "";
  (* a new run must not show the previous run's output as
     its own while queued/running (host refresh only
     overwrites on non-empty output) *)
  w.output_tail <- "";
  w.land_status <- "";
  w.committed_sha <- "";
  w.landed_sha <- "";
  w.landed_target <- "";
  reset_gates cfg w;
  w.run_id

let queued_conflict (w : worker) =
  fail
    "swarm: worker %S already has a queued task (queuedOrder %d: %S); \
     refusing to overwrite it -- wait for it to run, pool.kill it, or \
     dispatch under another name"
    w.name w.queued_order
    (let task = w.task in
     if String.length task <= 80 then task
     else utf8_truncate task 80 ^ "...")

(* Start a run on an existing pool member. Allocation
   fields in the input (model/tier/role/kind/quota)
   re-allocate and are recorded; without them the pool
   assignment is kept as-is. [from_queue] is promotion of
   a queued dispatch: its allocation/agent were applied
   at queue time (queued_input <> Null) and must not be
   re-inferred from an empty input. *)
let start_run_now ?parent_session_id ?(from_queue = false)
    ?(from_pending = false) ?reserved_run_id name input task_prompt =
  (* A kill/interrupt that landed after the reservation but
     before this spawn set kill_requested on a running record
     with no session/pid yet: its abort/signal had nothing to
     hit, and spawning now would orphan the new session
     behind the killed record its final transact writes.
     Settle the reservation as killed here (saved, not
     raised inside the transact, which would roll it back)
     and refuse the spawn. A kill landing after this check
     is caught by the reserved check below, the spawn
     orphan guard, or the kill's own late-session capture. *)
  (match reserved_run_id with
   | Some reserved ->
       let killed_before_spawn =
         transact (fun st ->
             match find_worker st name with
             | Some w
               when w.run_id = reserved && w.state = "running"
                    && w.kill_requested && w.session_id = ""
                    && w.pid = None ->
                 w.state <- "killed";
                 w.finished_at <- Some (now_ms ());
                 touch w;
                 (true, true)
             | _ -> (false, false))
       in
       if killed_before_spawn then
         fail
           "swarm: worker %S was killed before its reserved run \
            started; not started"
           name
   | None -> ());
  let worktree, log_path, model, agent, run_id, resume_id, variant,
      round_no, module_name, files_scope =
    transact (fun st ->
        let _ = refresh_all_local st in
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            (* start_run reserved this run atomically with
               its threads-slot check (state running, this
               run id, no session/pid yet): only spawn. A
               kill/retire landing in between changed the
               state -- honour it instead of spawning. *)
            (match reserved_run_id with
             | Some reserved ->
                 if
                   w.run_id <> reserved || w.state <> "running"
                   || w.kill_requested
                 then
                   fail
                     "swarm: worker %S changed before its reserved \
                      run started (now %s, run %d); not started"
                     name w.state w.run_id
             | None ->
                 if w.state = "retired" then
                   fail "swarm: worker %S is retired and cannot run"
                     name;
                 if w.state = "running" || w.state = "creating" then
                   fail "swarm: worker %S is already %s (pid %s)" name
                     w.state
                     (match w.pid with
                      | Some pid -> string_of_int pid
                      | None -> "unknown");
                 if w.state = "queued" && not from_queue then
                   queued_conflict w);
            if w.worktree = "" then
              fail
                "swarm: worker %S has no worktree (its pool-full \
                 dispatch never created one); pool.retry recreates \
                 it from the queued dispatch, or retire the name \
                 and dispatch again"
                name;
            (* from_pending: allocation was applied at
               creation and the record is the truth since
               (panel model/role/tier edits while queued for
               a pool slot must survive promotion, exactly as
               threads-queue promotion keeps them) *)
            if
              reserved_run_id = None
              && not
                   ((from_queue && w.queued_input <> Json.Null)
                   || from_pending)
            then apply_run_input st w input task_prompt;
            (* queued dispatch already began its run at
               queue time; promotion is that same run.
               A legacy queued record (run 0) begins here. *)
            let run_id =
              match reserved_run_id with
              | Some reserved -> reserved
              | None ->
                  if from_queue && w.run_id > 0 then w.run_id
                  else begin_run st.config w
            in
            if reserved_run_id = None then begin
              (match parent_session_id with
               | Some id when id <> "" ->
                   w.coordinator_session_id <- id
               | _ -> ());
              w.state <- "running";
              w.queued_order <- 0;
              w.queued_input <- Json.Null;
              w.queued_parent_session_id <- "";
              w.pid <- None;
              w.session_id <- "";
              w.task <- task_prompt;
              w.exit_code <- None;
              w.kill_requested <- false;
              w.interrupted <- false;
              w.started_at <- Some (now_ms ());
              w.finished_at <- None;
              touch w
            end;
            ( ( w.worktree,
                w.log_path,
                w.model,
                w.agent,
                run_id,
                w.resume_session_id,
                w.variant,
                w.round_no,
                w.module_name,
                w.files_scope ),
              true ))
  in
  (* Incremental brief: round 1 gets the full worker brief;
     later rounds on the fixed worker send only the delta
     plus ledger/scope pointers -- context resumes with the
     session, re-sending the whole brief each round was
     pure handoff cost. *)
  let prompt =
    if round_no <= 1 || resume_id = "" then worker_brief task_prompt
    else
      task_prompt
      ^ Printf.sprintf
          "\n\n[swarm delta round %d module %s] Continue in the            same session/worktree. Scoped files: [%s]. Coverage            ledger: swarm tool action ledger (transcribed !=            verified). Report per-file done|partial|not-started            via task.report; structured delivery goes on the            board, not only final text."
          round_no
          (if module_name = "" then "-" else module_name)
          (String.concat ", " files_scope)
  in
  try
    (* Prefer a real host child session (session.spawn reverse
       RPC: permission inheritance, coordinator wakeup on
       settle). Fall back to the opencode run subprocess only
       when the host has no session handler registered (older
       host / offline tests); any other host error is explicit,
       never a silent downgrade. OPENCODE_SWARM_HOST_SESSION=0
       forces the subprocess path. *)
    let host_spawn () =
      if not (host_session_enabled ()) then
        Error "host session disabled by OPENCODE_SWARM_HOST_SESSION=0"
      else
        try
          Plugin_sdk.call_host "session.spawn"
            (Json.Object
               ([
                  ("directory", str worktree);
                  ("prompt", str prompt);
                  ("title", str ("swarm-" ^ name));
                  ("background", Json.Bool true);
                ]
               @ (if model <> "" then [ ("model", str model) ] else [])
               @ (if agent <> "" then [ ("agent", str agent) ] else [])
               @ (if variant <> "" then [ ("variant", str variant) ]
                  else [])
               @ (if resume_id <> "" then
                    [ ("resumeSessionID", str resume_id) ]
                  else [])
               @
               match parent_session_id with
               | Some id when id <> "" -> [ ("parentSessionID", str id) ]
               | _ -> []))
        with exn -> Error (Printexc.to_string exn)
    in
    match host_spawn () with
    | Ok result -> (
        match jstr "sessionID" result with
        | Some session_id ->
            let settled_state =
              transact (fun st ->
                  match find_worker st name with
                  | Some w when w.run_id = run_id ->
                      w.session_id <- session_id;
                      touch w;
                      (* fast worker: its worker-done event may
                         already be on the board before the
                         sessionID lands here; settle now
                         instead of showing running (audit R5) *)
                      ignore (settle_from_board st w);
                      (w.state, true)
                  | _ -> ("gone", false))
            in
            (* killed/retired while session.spawn was in
               flight: the kill saw no session to abort, so
               abort the just-spawned session here instead
               of leaving it running orphaned in the
               worktree behind a killed record. A fast
               done/error settle is not aborted. *)
            if
              settled_state <> "running" && settled_state <> "done"
              && settled_state <> "error"
            then
              ignore
                (try
                   Plugin_sdk.call_host "session.abort"
                     (Json.Object [ ("sessionID", str session_id) ])
                 with exn -> Error (Printexc.to_string exn));
            0
        | None ->
            fail "swarm: host session.spawn returned no sessionID")
    | Error message
      when contains message "no session handler"
           || contains message "OPENCODE_SWARM_HOST_SESSION=0" ->
        let pid =
          spawn_worker ~name ~worktree ~log_path ~model ~agent ~prompt
        in
        let settled_state =
          transact (fun st ->
              match find_worker st name with
              | Some w when w.run_id = run_id ->
                  w.pid <- Some pid;
                  touch w;
                  (w.state, true)
              | _ -> ("gone", false))
        in
        (* Same orphan guard as the host-session path,
           including its done/error exclusion: a fast worker
           already reaped as done/error no longer owns this
           pid, and signalling it could hit a reused pid /
           process group. Only a kill/retire/gone record
           means the subprocess may still be running
           orphaned behind it. *)
        if
          settled_state <> "running" && settled_state <> "done"
          && settled_state <> "error"
        then signal_worker pid Sys.sigterm;
        pid
    | Error message ->
        fail "swarm: host session.spawn failed for worker %S: %s" name
          message
  with exn ->
    (* spawn failures are not all Swarm_error (mkdir/log
       open/opencode spawn are Unix_error): an unmarked
       failure stranded the reservation "running" with no
       pid/session, holding a threads slot forever *)
    let message =
      match exn with
      | Swarm_error message -> message
      | other -> "swarm: " ^ Printexc.to_string other
    in
    ignore
      (with_state (fun st ->
           match find_worker st name with
           | Some w when w.run_id = run_id && w.state = "running" ->
               w.state <- "error";
               w.output_tail <- message;
               w.finished_at <- Some (now_ms ());
               touch w;
               ((), true)
           | _ -> ((), false)));
    raise (Swarm_error message)

(* ---------- concurrency (threads) gate ----------
   threads = max simultaneously running workers (0 =
   unlimited). A start beyond the cap does not fail and is
   not dropped: the worker lands in state "queued" (task
   stored, FIFO queuedOrder) and is promoted when a slot
   frees -- on the worker-done / wakeup host event itself,
   from the scheduler thread (inline for subprocesses,
   detached promotion thread for host sessions), at plugin
   load, at the head of every tool call, inside wait_worker
   (parallel join), and after config.set raises threads.
   The queue never depends on the coordinator's next tool
   call to advance. *)

let running_count st =
  List.length
    (List.filter (fun (w : worker) -> w.state = "running") st.workers)

let queued_count st =
  List.length
    (List.filter (fun (w : worker) -> w.state = "queued") st.workers)

let slot_free st =
  st.config.threads <= 0 || running_count st < st.config.threads

let start_run ?parent_session_id ?(from_pending = false) name input prompt =
  let reserved_run_id =
    transact (fun st ->
        (* refresh dirty must propagate: discarding it left
           settled host workers persisted as "running"
           (audit R5) *)
        let _dirty = refresh_all_local st in
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            if w.state = "retired" then
              fail "swarm: worker %S is retired and cannot run" name;
            if w.state = "running" || w.state = "creating" then
              fail "swarm: worker %S is already %s" name w.state;
            (* a queued task is a real task: a second
               same-name dispatch must not silently replace
               it (audit R3) *)
            if w.state = "queued" then queued_conflict w;
            if slot_free st then begin
              (* Reserve the slot in this same transaction:
                 checking here and marking running in a
                 second transaction (start_run_now) let a
                 concurrent promoter/dispatch see the same
                 free slot and overshoot the threads cap.
                 The record lands running with the new run
                 id; start_run_now only spawns. *)
              if w.worktree = "" then
                fail
                  "swarm: worker %S has no worktree (its pool-full \
                   dispatch never created one); pool.retry \
                   recreates it from the queued dispatch, or \
                   retire the name and dispatch again"
                  name;
              if not from_pending then
                apply_run_input st w input prompt;
              let run_id = begin_run st.config w in
              (match parent_session_id with
               | Some id when id <> "" ->
                   w.coordinator_session_id <- id
               | _ -> ());
              w.state <- "running";
              w.queued_order <- 0;
              w.queued_input <- Json.Null;
              w.queued_parent_session_id <- "";
              w.pid <- None;
              w.session_id <- "";
              w.task <- prompt;
              w.exit_code <- None;
              w.kill_requested <- false;
              w.interrupted <- false;
              w.started_at <- Some (now_ms ());
              w.finished_at <- None;
              touch w;
              (Some run_id, true)
            end
            else begin
              (* record the dispatch exactly as asked:
                 allocation/agent applied now (visible in
                 pool.list, validated at dispatch), the
                 fields + parent session persisted for
                 promotion (audit R4) *)
              if not from_pending then
                apply_run_input st w input prompt;
              ignore (begin_run st.config w);
              w.state <- "queued";
              w.session_id <- "";
              w.pid <- None;
              w.task <- prompt;
              w.exit_code <- None;
              w.kill_requested <- false;
              w.interrupted <- false;
              (* queued has not started: the previous run's
                 startedAt must not read as this run's *)
              w.started_at <- None;
              w.finished_at <- None;
              w.queued_at <- now_ms ();
              w.queued_order <- st.next_seq;
              st.next_seq <- st.next_seq + 1;
              w.queued_input <-
                (match input with
                 | Json.Object fields ->
                     Json.Object
                       (List.filter
                          (fun (key, _) ->
                            List.mem key
                              [
                                "model";
                                "tier";
                                "role";
                                "kind";
                                "taskKind";
                                "quota";
                                "quotaState";
                                "agent";
                                "files";
                                "filesScope";
                                "module";
                                "affinity";
                              ])
                          fields)
                 | _ -> Json.Object []);
              w.queued_parent_session_id <-
                Option.value parent_session_id ~default:"";
              (match parent_session_id with
               | Some id when id <> "" ->
                   w.coordinator_session_id <- id
               | _ -> ());
              touch w;
              (None, true)
            end)
  in
  match reserved_run_id with
  | None -> 0
  | Some run_id ->
      start_run_now ?parent_session_id ~from_pending
        ~reserved_run_id:run_id name input prompt

(* Promote queued dispatches in FIFO order. Two kinds
   share the queue: a run queued behind the threads cap
   (member + worktree exist, needs a running slot) and a
   pending-pool creation queued behind the pool cap
   (needs a pool slot, plus a running slot when it carries
   a prompt). The first promotable entry goes first; an
   entry blocked on one cap does not block entries that
   only need the other. *)
let rec promote_queued ?parent_session_id ?(refreshed = false) () =
  let next =
    transact (fun st ->
        let dirty = refresh_all_local st in
        (* A kill/interrupt that landed while queued set
           kill_requested; the claim below used to clear it
           and spawn anyway, so the kill's final transact
           marked the record killed while the just-spawned
           session/pid (never captured, flag cleared) ran
           orphaned. Honour the flag here instead: settle
           killed, never spawn. Also covers a flag persisted
           by a crash between the kill's two transactions. *)
        let settled_killed = ref false in
        List.iter
          (fun (w : worker) ->
            if w.state = "queued" && w.kill_requested then begin
              let pending = is_pending_pool w in
              w.state <- "killed";
              w.queued_order <- 0;
              if not pending then begin
                w.queued_input <- Json.Null;
                w.queued_parent_session_id <- ""
              end;
              if w.finished_at = None then
                w.finished_at <- Some (now_ms ());
              touch w;
              settled_killed := true
            end)
          st.workers;
        let dirty = dirty || !settled_killed in
        let queued =
          List.filter (fun (w : worker) -> w.state = "queued") st.workers
          |> List.sort (fun a b -> compare a.queued_order b.queued_order)
        in
        (* a pending dispatch stored before the message
           alias was recorded in task: recover it from the
           queued input instead of promoting to idle and
           losing the task *)
        let effective_task (w : worker) =
          if String.trim w.task <> "" then w.task
          else Option.value (prompt_text w.queued_input) ~default:""
        in
        let promotable (w : worker) =
          if is_pending_pool w then
            active_count st < pool_cap st
            && (effective_task w = ""
                || jbool "spawn" w.queued_input = Some false
                || slot_free st)
          else
            (* a queued run with no worktree can never spawn
               (legacy/hand-edited record): it stays queued
               and visible instead of head-of-line blocking
               every later promotable dispatch forever *)
            w.worktree <> "" && slot_free st
        in
        match List.find_opt promotable queued with
        | None -> (None, dirty)
        | Some w ->
            let pending = is_pending_pool w in
            let task = effective_task w in
            let queued_input =
              if w.queued_input = Json.Null then Json.Object []
              else w.queued_input
            in
            let queued_parent = w.queued_parent_session_id in
            (* Claim a pending-pool entry before releasing the
               lock: finish_creation runs git for seconds
               outside it, and a second promoter (scheduler
               thread vs tool-call head, or another server)
               picking the same placeholder raced the worktree
               add and could mark the winner's creation error.
               "creating" also reserves the pool slot
               (active_count excludes only queued pending). *)
            let reserved_run_id =
              if pending then begin
                w.state <- "creating";
                touch w;
                None
              end
              else if w.worktree = "" then
                (* no worktree to spawn in: leave it queued,
                   start_run_now fails with the retry hint;
                   claiming it running first would strand it
                   running with no session/pid forever *)
                None
              else begin
                (* Reserve the threads slot in this same
                   transaction, exactly as start_run does:
                   checking slot_free here and marking running
                   in start_run_now let two promoters (scheduler
                   thread vs tool call, or another server) each
                   see the same free slot, pick different queued
                   workers, and overshoot the threads cap.
                   start_run_now only spawns the reserved run. *)
                if w.run_id = 0 then ignore (begin_run st.config w);
                (match
                   if queued_parent <> "" then Some queued_parent
                   else parent_session_id
                 with
                 | Some id when id <> "" ->
                     w.coordinator_session_id <- id
                 | _ -> ());
                w.state <- "running";
                w.queued_order <- 0;
                w.queued_input <- Json.Null;
                w.queued_parent_session_id <- "";
                w.pid <- None;
                w.session_id <- "";
                w.task <- task;
                w.exit_code <- None;
                w.kill_requested <- false;
                w.interrupted <- false;
                w.started_at <- Some (now_ms ());
                w.finished_at <- None;
                touch w;
                Some w.run_id
              end
            in
            ( Some
                ( w.name,
                  pending,
                  task,
                  queued_input,
                  queued_parent,
                  reserved_run_id ),
              dirty || pending || reserved_run_id <> None ))
  in
  match next with
  | None ->
      (* queue blocked on a possibly-stale running record:
         one host-status refresh, then re-check *)
      if not refreshed then begin
        (* Only a queue a settled running record could
           actually unblock earns the host refresh: a
           pending-pool entry blocked on the pool cap stays
           blocked when a running worker settles to done
           (done still occupies a pool slot), so refreshing
           on every tool call while it waits is pure RPC
           churn. *)
        let blocked =
          transact (fun st ->
              let effective_task (w : worker) =
                if String.trim w.task <> "" then w.task
                else Option.value (prompt_text w.queued_input) ~default:""
              in
              ( (not (slot_free st))
                && List.exists
                     (fun (w : worker) ->
                       w.state = "queued"
                       && ((not (is_pending_pool w))
                          || active_count st < pool_cap st
                             && effective_task w <> ""
                             && jbool "spawn" w.queued_input
                                <> Some false))
                     st.workers
                && List.exists
                     (fun (w : worker) ->
                       w.state = "running" && w.session_id <> "")
                     st.workers,
                false ))
        in
        if blocked then begin
          refresh_host_workers ();
          promote_queued ?parent_session_id ~refreshed:true ()
        end
      end
  | Some (name, pending, prompt, queued_input, queued_parent, reserved_run_id)
    -> (
      let parent_session_id =
        if queued_parent <> "" then Some queued_parent
        else parent_session_id
      in
      let outcome =
        try
          if pending then begin
            (* create the worktree now that a pool slot is
               free, then start the stored task in it *)
            let context =
              Json.Object
                (match jstr "sessionID" queued_input with
                 | Some id -> [ ("sessionID", str id) ]
                 | None -> [])
            in
            let landed_idle =
              finish_creation name queued_input context
            in
            if
              landed_idle && prompt <> ""
              && jbool "spawn" queued_input <> Some false
            then
              ignore
                (start_run ?parent_session_id ~from_pending:true name
                   queued_input prompt)
          end
          else
            ignore
              (start_run_now ?parent_session_id ~from_queue:true
                 ?reserved_run_id name queued_input prompt);
          Ok ()
        with
        | Swarm_error message -> Error message
        | exn ->
            (* finish_creation mkdir/git failures are
               Unix_error: uncaught, the pending record
               stayed "creating" forever, unpromotable and
               unretryable *)
            Error ("swarm: " ^ Printexc.to_string exn)
      in
      match outcome with
      | Ok () -> promote_queued ?parent_session_id ~refreshed ()
      | Error message ->
          (* A pending creation that fails keeps its record
             as error (never silently dropped); a run spawn
             failure is already marked error by
             start_run_now. Move on only if it left the
             queue, else stop to avoid a spin loop. *)
          let still =
            transact (fun st ->
                match find_worker st name with
                | Some w
                  when pending && w.isolation = "pending-pool"
                       && (w.state = "queued" || w.state = "creating") ->
                    w.state <- "error";
                    w.output_tail <- message;
                    w.finished_at <- Some (now_ms ());
                    w.queued_order <- 0;
                    touch w;
                    (false, true)
                | Some w -> (w.state = "queued", false)
                | None -> (false, false))
          in
          if not still then
            promote_queued ?parent_session_id ~refreshed ())


(* Event-driven promotion from the scheduler thread. The host
   services reverse RPCs only while awaiting a reply to a
   request it sent (tool call, emit_event, load), so a
   session.spawn issued from the scheduler thread cannot
   complete until the next host request -- but issuing it on
   a detached thread queues the frame for exactly that next
   request (e.g. the emit_event delivery for another worker)
   without blocking tick/reaping, and without waiting for
   the coordinator's next tool call to *start* promotion.
   One promotion thread at a time: if the host never sends
   another request it simply stays parked in call_host and
   no threads pile up. Raced promoters are safe: the
   promotion transaction claims the entry (pending-pool ->
   creating, threads-queue -> running reservation) before
   releasing the state lock. *)
let promotion_mutex = Mutex.create ()
let promotion_in_flight = ref false

let promote_queued_async () =
  let start =
    Mutex.lock promotion_mutex;
    let start = not !promotion_in_flight in
    if start then promotion_in_flight := true;
    Mutex.unlock promotion_mutex;
    start
  in
  if start then
    ignore
      (Thread.create
         (fun () ->
           (try promote_queued () with _ -> ());
           Mutex.lock promotion_mutex;
           promotion_in_flight := false;
           Mutex.unlock promotion_mutex)
         ())

(* Tell the host to stop a worker's child session. Marking
   the worker killed locally without this leaves the host
   session running behind a UI that shows the task
   terminated (external audit item 2). Best-effort: the
   local kill/state transition proceeds either way. *)
let abort_host_session session_id =
  if session_id <> "" then
    ignore
      (try
         Plugin_sdk.call_host "session.abort"
           (Json.Object [ ("sessionID", str session_id) ])
       with exn -> Error (Printexc.to_string exn))

let wait_worker name ~timeout_ms ~kill_on_timeout =
  let deadline =
    match timeout_ms with
    | Some ms when ms > 0 ->
        Some (Unix.gettimeofday () +. (float_of_int ms /. 1000.0))
    | _ -> None
  in
  let rec loop () =
    (* a queued worker (threads cap) is promoted here as
       slots free, so a parallel join drains the queue *)
    (try promote_queued () with _ -> ());
    let snapshot, state =
      transact (fun st ->
          (* target worker only: a host session.status RPC
             per running worker, every poll, under the state
             lock, starved every other swarm call *)
          match find_worker st name with
          | None -> fail "swarm: no worker named %S" name
          | Some w ->
              let dirty = refresh_worker w in
              ((worker_to_json ~cfg:st.config w, w.state), dirty))
    in
    if
      state <> "running" && state <> "creating" && state <> "queued"
    then (snapshot, false)
    else
      (* Host cancel (tool-call timeout at the host) stops
         the wait the same way the join deadline does; with
         killOnTimeout it also stops the worker itself. *)
      let expired =
        Plugin_sdk.cancelled ()
        ||
        match deadline with
        | Some limit -> Unix.gettimeofday () >= limit
        | None -> false
      in
      if expired then
          if kill_on_timeout then begin
            let pid, session_id, run_id =
              transact (fun st ->
                  match find_worker st name with
                  | Some w
                    when w.state = "running" || w.state = "queued"
                         || w.state = "creating" ->
                      w.kill_requested <- true;
                      ((w.pid, w.session_id, w.run_id), true)
                  | Some w -> ((None, "", w.run_id), false)
                  | None -> ((None, "", -1), false))
            in
            (match pid with
             | Some pid -> signal_worker pid Sys.sigkill
             | None -> ());
            abort_host_session session_id;
            sleep_ms 100;
            let snapshot, late_session, late_pid =
              transact (fun st ->
                  let dirty = refresh_all_local st in
                  match find_worker st name with
                  | Some w ->
                      (* promoted+spawned after the snapshot:
                         its session/pid was never aborted/
                         signalled -- capture before marking
                         killed, same as kill/interrupt *)
                      let late_session =
                        if
                          w.run_id = run_id && w.kill_requested
                          && (w.state = "running"
                             || w.state = "killed")
                          && w.session_id <> ""
                          && w.session_id <> session_id
                        then w.session_id
                        else ""
                      in
                      let late_pid =
                        if
                          w.run_id = run_id && w.kill_requested
                          && w.state = "running" && w.pid <> pid
                        then w.pid
                        else None
                      in
                      (* same run only: the waited run may have
                         finished and the name been redispatched
                         during the grace sleep -- marking that
                         new run killed (without aborting its
                         session, which the run-guarded late
                         capture above rightly skips) orphans it
                         behind a killed record *)
                      if
                        w.run_id = run_id && w.kill_requested
                        && (w.state = "running" || w.state = "queued"
                           || w.state = "creating")
                      then begin
                        w.state <- "killed";
                        w.queued_order <- 0;
                        if w.isolation <> "pending-pool" then begin
                          w.queued_input <- Json.Null;
                          w.queued_parent_session_id <- ""
                        end;
                        w.finished_at <- Some (now_ms ());
                        touch w
                      end;
                      ((worker_to_json ~cfg:st.config w, late_session, late_pid),
                       dirty || true)
                  | None -> fail "swarm: no worker named %S" name)
            in
            abort_host_session late_session;
            (match late_pid with
             | Some pid -> signal_worker pid Sys.sigkill
             | None -> ());
            (snapshot, true)
          end
          else (snapshot, true)
      else begin
        sleep_ms 200;
        loop ()
      end
  in
  loop ()

(* Worktree is kept until land: removing it before land
   while it holds uncommitted changes would destroy the
   only copy of that work (the branch cannot carry it).
   Refuse unless force:true. A clean unlanded worktree may
   go: the branch stays and land retired-branch merges it. *)
let worktree_dirty worktree =
  if worktree = "" || not (Sys.file_exists worktree) then false
  else
    let code, status =
      run_capture (git_bin ()) [ "-C"; worktree; "status"; "--porcelain" ]
    in
    (* Unknown is dirty: a worktree git cannot even stat
       (corrupt .git file, plain dir at the path) must not
       read as clean and be force-removed with whatever
       uncommitted work it holds. *)
    code <> 0 || String.trim status <> ""

let remove_worker_worktree ~repo ~worktree ~force ~land_status =
  ignore land_status;
  if worktree = "" || worktree = repo then ""
  else if not (Sys.file_exists worktree) then ""
  else if (not force) && worktree_dirty worktree then
    (* Even after land: edits made in the worktree after
       the merge are unlanded work, and a landed record
       must not let retire --force-remove them silently. *)
    Printf.sprintf
      "worktree %s kept: uncommitted changes (land or commit them \
       first, or retire with force:true to discard)"
      worktree
  else
    let code, output =
      run_capture (git_bin ())
        [ "-C"; repo; "worktree"; "remove"; "--force"; worktree ]
    in
    if code = 0 then ""
    else
      Printf.sprintf "git worktree remove failed for %s: %s" worktree
        output

let kill_or_retire name ~retire ~remove_worktree ?(force = false) () =
  let pid, state, repo, worktree, session_id, land_status, run_id =
    transact (fun st ->
        let _dirty = refresh_all_local st in
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            if
              w.state = "running" || w.state = "queued"
              || w.state = "creating"
            then w.kill_requested <- true;
            ( ( w.pid,
                w.state,
                w.repo,
                w.worktree,
                w.session_id,
                w.land_status,
                w.run_id ),
              true ))
  in
  if state = "running" then abort_host_session session_id;
  if state = "retired" && retire then
    (* idempotent retire: name already burned; a repeated
       retire with removeWorktree still cleans up *)
    let warning =
      if remove_worktree then
        remove_worker_worktree ~repo ~worktree ~force ~land_status
      else ""
    in
    (worker_snapshot name, warning)
  else begin
    (match (state, pid) with
     | "running", Some pid ->
         signal_worker pid Sys.sigterm;
         let deadline = Unix.gettimeofday () +. 2.0 in
         let rec wait_grace () =
           let current =
             transact (fun st ->
                 let dirty = refresh_all_local st in
                 match find_worker st name with
                 | Some w -> (w.state, dirty)
                 | None -> ("gone", dirty))
           in
           if current = "running" && Unix.gettimeofday () < deadline then
             begin
               sleep_ms 50;
               wait_grace ()
             end
         in
         wait_grace ();
         let current =
           transact (fun st ->
               let dirty = refresh_all_local st in
               match find_worker st name with
               | Some w -> (w.state, dirty)
               | None -> ("gone", dirty))
         in
         if current = "running" then begin
           signal_worker pid Sys.sigkill;
           sleep_ms 200
         end
     | _ -> ());
    let snapshot, late_session, late_pid, applied =
      transact (fun st ->
          let _ = refresh_all_local st in
          match find_worker st name with
          | None -> fail "swarm: no worker named %S" name
          | Some w ->
              (* Same run only, like the late capture below:
                 a done/idle snapshot carries no kill_requested,
                 and a redispatch during the grace wait is a
                 new run this kill/retire never saw -- marking
                 it killed/retired without aborting its
                 session orphans it behind a dead record, and
                 removing its (clean) worktree under it is
                 worse. The snapshot result shows the new run
                 still alive instead. *)
              let same_run = w.run_id = run_id in
              (* A queued dispatch promoted (and spawned)
                 after the snapshot above carries a session/pid
                 the snapshot abort/signal never saw: capture
                 it before marking killed/retired, or it keeps
                 running orphaned behind the dead record. A
                 natural done/error is not captured. *)
              let late_session =
                if
                  w.run_id = run_id && w.kill_requested
                  && (w.state = "running" || w.state = "killed")
                  && w.session_id <> "" && w.session_id <> session_id
                then w.session_id
                else ""
              in
              let late_pid =
                if
                  w.run_id = run_id && w.kill_requested
                  && w.state = "running" && w.pid <> pid
                then w.pid
                else None
              in
              if same_run && (w.state = "running" || not retire) then begin
                (* kill (or a kill that raced a natural exit
                   keeps the natural terminal state). Creating
                   too: finish_creation honours kill_requested
                   and never starts it, and a stale creating
                   record (creator crashed) otherwise stayed
                   creating forever, holding its pool slot
                   against every later kill. *)
                if
                  w.state = "running" || w.state = "queued"
                  || w.state = "creating"
                then begin
                  w.state <- "killed";
                  w.queued_order <- 0;
                  (* a killed pending-pool dispatch keeps its
                     creation input: pool.retry recreates the
                     worktree from it instead of spawning in "" *)
                  if w.isolation <> "pending-pool" then begin
                    w.queued_input <- Json.Null;
                    w.queued_parent_session_id <- ""
                  end;
                  w.finished_at <- Some (now_ms ());
                  w.output_tail <- tail_of_file w.log_path 4000
                end
              end;
              (* natural done/error racing the kill (a settle
                 under kill_requested reads killed): clear the
                 flag, or retry treats the finished run as an
                 unsettled kill *)
              if
                w.run_id = run_id && w.kill_requested
                && (w.state = "done" || w.state = "error")
              then w.kill_requested <- false;
              if same_run && retire then begin
                w.state <- "retired";
                (* a queued/creating worker retired before it
                   ever ran kept its queue order/input and the
                   kill flag: the retired record then read as
                   still queued (queuedOrder > 0, a stored
                   dispatch nobody will promote or retry --
                   retry refuses retired names). Retire is
                   terminal, clear the queue like kill does. *)
                w.queued_order <- 0;
                w.queued_input <- Json.Null;
                w.queued_parent_session_id <- "";
                w.kill_requested <- false;
                if w.finished_at = None then
                  w.finished_at <- Some (now_ms ());
                if not (List.mem name st.retired_names) then
                  st.retired_names <- st.retired_names @ [ name ]
              end;
              if same_run then touch w;
              ( ( worker_to_json ~cfg:st.config w,
                  late_session,
                  late_pid,
                  same_run ),
                true ))
    in
    abort_host_session late_session;
    (match late_pid with
     | Some pid -> signal_worker pid Sys.sigterm
     | None -> ());
    let warning =
      if applied && retire && remove_worktree then
        remove_worker_worktree ~repo ~worktree ~force ~land_status
      else if retire && remove_worktree then
        "worktree kept: worker was redispatched during retire"
      else ""
    in
    (snapshot, warning)
  end

(* Interrupt: stop the current run but keep the worker,
   its worktree and every uncommitted change in it, so
   pool.retry can re-dispatch in the same worktree. A
   queued dispatch is cancelled the same way (task kept
   for retry). State is "killed" + interrupted:true. *)
let interrupt_worker name =
  let pid, state, session_id, run_id =
    transact (fun st ->
        let _ = refresh_all_local st in
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            (* validate before mutating: a refused interrupt
               must not leave kill_requested set on a pending
               or terminal worker *)
            if is_pending_pool w then
              fail
                "swarm: worker %S is queued for a pool slot \
                 (pending-pool); pool.kill cancels it, interrupt \
                 applies to a running worker"
                name;
            if w.state <> "running" && w.state <> "queued" then
              fail
                "swarm: worker %S is %s, not running; nothing to \
                 interrupt"
                name w.state;
            w.kill_requested <- true;
            ((w.pid, w.state, w.session_id, w.run_id), true))
  in
  if state = "running" then abort_host_session session_id;
  let pid_settled = ref true in
  (match (state, pid) with
   | "running", Some pid ->
       signal_worker pid Sys.sigterm;
       let current_state () =
         transact (fun st ->
             let dirty = refresh_all_local st in
             match find_worker st name with
             | Some w -> (w.state, dirty)
             | None -> ("gone", dirty))
       in
       let wait_until deadline =
         let rec loop () =
           if
             current_state () = "running"
             && Unix.gettimeofday () < deadline
           then begin
             sleep_ms 50;
             loop ()
           end
         in
         loop ()
       in
       wait_until (Unix.gettimeofday () +. 2.0);
       if current_state () = "running" then begin
         signal_worker pid Sys.sigkill;
         wait_until (Unix.gettimeofday () +. 1.0)
       end;
       (* SIGKILL did not reap it (uninterruptible sleep,
          pid in another namespace): marking killed here let
          pool.retry spawn a second process in the same
          worktree -- the pid analogue of the host-session
          unsettled guard below. Leave it running +
          kill_requested and report unsettled. *)
       if current_state () = "running" then pid_settled := false
   | _ -> ());
  (* host session: wait briefly for the abort to settle so
     a following retry never runs two sessions in one
     worktree; if it does not settle, say so in the result
     and let retry refuse rather than double-run *)
  let host_settled =
    if state <> "running" || session_id = "" || not (host_session_enabled ())
    then true
    else
      let deadline = Unix.gettimeofday () +. 3.0 in
      let rec poll () =
        match
          (try
             Plugin_sdk.call_host "session.status"
               (Json.Object [ ("sessionID", str session_id) ])
           with exn -> Error (Printexc.to_string exn))
        with
        | Ok result -> (
            match jstr "state" result with
            | Some ("done" | "error" | "idle") -> true
            | _ ->
                if Unix.gettimeofday () >= deadline then false
                else begin
                  sleep_ms 100;
                  poll ()
                end)
        | Error _ ->
            (* unknown is not settled: a transient status RPC
               failure must not report settled and let retry
               double-run the worktree; keep polling to the
               deadline, then say unsettled *)
            if Unix.gettimeofday () >= deadline then false
            else begin
              sleep_ms 100;
              poll ()
            end
      in
      poll ()
  in
  let snapshot, late_session, late_pid =
    transact (fun st ->
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            (* A queued dispatch promoted and spawned after
               the snapshot carries a session/pid the abort/
               signal above never saw (snapshot state was
               queued, so both were skipped): capture it
               before marking killed, or it runs orphaned
               behind the interrupted record. *)
            let late_session =
              if
                w.run_id = run_id && w.kill_requested
                && (w.state = "running" || w.state = "killed")
                && w.session_id <> "" && w.session_id <> session_id
              then w.session_id
              else ""
            in
            let late_pid =
              if
                w.run_id = run_id && w.kill_requested
                && w.state = "running" && w.pid <> pid
              then w.pid
              else None
            in
            (* The grace wait above can settle the record
               first (refresh reaps the SIGTERM'd subprocess,
               a worker-done event settles the host session
               as killed under kill_requested): that settle
               must not swallow the interrupted mark, or the
               result reads as a plain kill. A natural done
               in the same window is not an interrupt. *)
            let marked =
              !pid_settled && w.run_id = run_id
              && (w.state = "running" || w.state = "queued"
                 || (w.state = "killed" && w.kill_requested))
            in
            if marked then begin
              w.state <- "killed";
              w.queued_order <- 0;
              w.queued_input <- Json.Null;
              w.queued_parent_session_id <- "";
              if w.finished_at = None then
                w.finished_at <- Some (now_ms ());
              if w.log_path <> "" then begin
                let tail = tail_of_file w.log_path 4000 in
                if tail <> "" then w.output_tail <- tail
              end;
              w.interrupted <- true;
              touch w
            end;
            (* A natural done/error in the window (a settle
               under kill_requested reads killed, never done)
               must not keep the flag: pool.retry reads it as
               an unsettled kill and refuses past a status
               error forever. *)
            let cleared =
              (not marked) && w.run_id = run_id && w.kill_requested
              && (w.state = "done" || w.state = "error")
            in
            if cleared then begin
              w.kill_requested <- false;
              touch w
            end;
            if marked then begin
            ignore
              (append_board st ~channel:"swarm" ~kind:"interrupted"
                 ~text:
                   (Printf.sprintf
                      "worker %s interrupted; worktree %s kept for retry"
                      name w.worktree)
                 ~from_:"coordinator" ~to_:"coordinator" ~task_id:""
                 ~claim_ref:""
                 ~meta:
                   (Json.Object
                      [ ("worker", str name); ("taskRunId", num w.run_id) ]))
            end;
            ((worker_to_json ~cfg:st.config w, late_session, late_pid),
             marked || cleared))
  in
  abort_host_session late_session;
  (match late_pid with
   | Some pid -> signal_worker pid Sys.sigterm
   | None -> ());
  (* a late session/pid was only just told to stop: not
     settled yet, so retry refuses until it actually is *)
  ( snapshot,
    host_settled && !pid_settled && late_session = "" && late_pid = None )

(* Retry: re-dispatch a killed/error/interrupted (or done)
   worker in its SAME worktree -- uncommitted changes,
   branch and partial output are exactly where the last
   run left them; nothing is committed or cleaned first.
   A running worker is interrupted first. Default prompt
   is the original task. *)
let retry_worker input context =
  let name =
    match jstr_any [ "name"; "worker" ] input with
    | Some name -> name
    | None -> fail "swarm: pool.retry needs a worker name"
  in
  let ( state,
        worktree,
        branch,
        task,
        pending,
        session_id,
        queued_input,
        prev_pid,
        prev_unsettled ) =
    transact (fun st ->
        let dirty = refresh_all_local st in
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            ( ( w.state,
                w.worktree,
                w.branch,
                w.task,
                is_pending_pool w,
                w.session_id,
                w.queued_input,
                w.pid,
                w.interrupted || w.kill_requested ),
              dirty ))
  in
  if pending then
    fail "swarm: worker %S is already queued for a pool slot" name;
  if state = "retired" then
    fail
      "swarm: worker %S is retired; land its branch (pool.land) or \
       dispatch the name again (it auto-increments)"
      name;
  if state = "queued" then
    fail "swarm: worker %S already has a queued task" name;
  if state = "creating" then
    fail
      "swarm: worker %S is still being created (worktree/promotion \
       in flight); retry once it settles"
      name;
  let interrupted_first =
    if state = "running" then begin
      let _snapshot, settled = interrupt_worker name in
      if not settled then
        fail
          "swarm: worker %S interrupted but its previous run has not \
           settled (host session or subprocess still alive); retry \
           again in a moment (refusing to run two runs in worktree %s)"
          name worktree;
      true
    end
    else false
  in
  (* A previous interrupt/kill whose host session never
     settled must not double-run on the second retry either:
     the first retry refuses, and so does every retry until
     the old session is actually terminal. *)
  if
    (not interrupted_first) && session_id <> ""
    && host_session_enabled ()
  then begin
    match
      (try
         Plugin_sdk.call_host "session.status"
           (Json.Object [ ("sessionID", str session_id) ])
       with exn -> Error (Printexc.to_string exn))
    with
    | Ok result when jstr "state" result = Some "running" ->
        fail
          "swarm: worker %S previous host session %s is still \
           running; retry again once it settles (refusing to run \
           two sessions in worktree %s)"
          name session_id worktree
    | Error message when prev_unsettled ->
        (* unknown is not settled for an interrupted/killed
           run (interrupt's own poll treats it the same): a
           transient status failure must not let retry
           double-run the worktree. A naturally done/error
           worker may retry past a status error -- its
           session may simply be gone. *)
        fail
          "swarm: worker %S previous host session %s settle state \
           unknown (%s); retry again in a moment (refusing to run \
           two sessions in worktree %s)"
          name session_id message worktree
    | _ -> ()
  end;
  (* subprocess analogue: kill marks killed after SIGKILL +
     a short grace even if the process group is still alive
     (uninterruptible sleep); retry must not spawn a second
     process into the same worktree *)
  (match prev_pid with
   | Some pid
     when (not interrupted_first) && prev_unsettled
          && List.mem state [ "killed"; "error" ]
          && (match Unix.waitpid [ Unix.WNOHANG ] pid with
              | 0, _ -> true
              | _, _ -> false
              | exception Unix.Unix_error (Unix.ECHILD, _, _) ->
                  (* not our child: zombie still answers
                     kill(pid,0), /proc state Z is settled *)
                  let zombie =
                    match
                      read_file_opt (Printf.sprintf "/proc/%d/stat" pid)
                    with
                    | Some text -> (
                        match String.rindex_opt text ')' with
                        | Some close ->
                            String.length text > close + 2
                            && text.[close + 2] = 'Z'
                        | None -> false)
                    | None -> false
                  in
                  (not zombie)
                  && (try
                        Unix.kill (-pid) 0;
                        true
                      with _ -> (
                        try
                          Unix.kill pid 0;
                          true
                        with _ -> false))
              | exception _ -> false) ->
       fail
         "swarm: worker %S previous subprocess (pid %d) is still \
          alive; retry again once it exits (refusing to run two \
          processes in worktree %s)"
         name pid worktree
   | _ -> ());
  (* Killed/errored pending-pool dispatch: no worktree was
     ever created. Recreate it from the stored creation
     input (the worker already occupies a pool slot as
     killed/error, so this does not jump the pool cap). *)
  let worktree =
    if worktree <> "" then worktree
    else
      match queued_input with
      | Json.Object _ ->
          let context =
            Json.Object
              (match jstr "sessionID" queued_input with
               | Some id -> [ ("sessionID", str id) ]
               | None -> [])
          in
          (* clear the stale kill flag from the kill that
             stranded this dispatch: finish_creation revive
             treats a kill_requested it sees as a fresh kill
             during recreation, which must not be resurrected *)
          ignore
            (transact (fun st ->
                 match find_worker st name with
                 | Some w
                   when List.mem w.state [ "killed"; "error" ] ->
                     w.kill_requested <- false;
                     ((), true)
                 | _ -> ((), false)));
          if not (finish_creation ~revive:true name queued_input context)
          then
            fail
              "swarm: worker %S was killed or retired while its \
               worktree was being recreated; not retried"
              name;
          transact (fun st ->
              match find_worker st name with
              | Some w -> (w.worktree, false)
              | None -> fail "swarm: no worker named %S" name)
      | _ ->
          fail
            "swarm: worker %S has no worktree and no stored \
             creation input to recreate it from; retire the name \
             and dispatch again"
            name
  in
  if branch <> "" && not (Sys.file_exists worktree) then
    if jbool "recreateWorktree" input = Some true then begin
      let repo =
        transact (fun st ->
            match find_worker st name with
            | Some w -> (w.repo, false)
            | None -> fail "swarm: no worker named %S" name)
      in
      mkdir_p (Filename.dirname worktree);
      let code, output =
        run_capture (git_bin ())
          [ "-C"; repo; "worktree"; "add"; worktree; branch ]
      in
      if code <> 0 then
        fail "swarm: cannot recreate worktree %s for retry: %s" worktree
          output
    end
    else
      fail
        "swarm: worker %S worktree %s is gone; pass \
         recreateWorktree:true to re-add it from branch %s"
        name worktree branch;
  let prompt =
    match prompt_text input with
    | Some prompt -> prompt
    | None ->
        if String.trim task = "" then
          fail "swarm: worker %S has no task to retry; pass prompt" name
        else task
  in
  let pid =
    start_run ?parent_session_id:(jstr "sessionID" context) name input
      prompt
  in
  (name, pid, interrupted_first, worktree)

(* pool.gate: record a gate verdict for a worker.
   status passed|failed|pending (aliases pass/approve,
   fail/reject). Board entry kind "gate" so coordinators
   polling board.list sinceSeq see verdicts as
   notifications. *)
let gate_action input context =
  let name =
    match jstr_any [ "name"; "worker" ] input with
    | Some name -> name
    | None -> fail "swarm: pool.gate needs a worker name"
  in
  let gate =
    match jstr_any [ "gate"; "kind" ] input with
    | Some raw -> (
        match lowercase (String.trim raw) with
        | "review" | "require-review" | "require_review" -> "review"
        | "test" | "require-test" | "require_test" -> "test"
        | "acceptance" | "accept" | "require-acceptance" -> "acceptance"
        | other ->
            fail
              "swarm: unknown gate %S (expected review, test or \
               acceptance)"
              other)
    | None -> fail "swarm: pool.gate needs gate: review|test|acceptance"
  in
  let status =
    match jstr_any [ "status"; "verdict" ] input with
    | Some raw -> (
        match lowercase (String.trim raw) with
        | "passed" | "pass" | "approved" | "approve" | "ok" -> "passed"
        | "failed" | "fail" | "rejected" | "reject" -> "failed"
        | "changes" | "changes-requested" | "request-changes" ->
            "changes-requested"
        | "pending" | "reset" -> "pending"
        | other ->
            fail
              "swarm: unknown gate status %S (expected passed, failed, \
               changes-requested or pending)"
              other)
    | None ->
        fail
          "swarm: pool.gate needs status: \
           passed|failed|changes-requested|pending"
  in
  let note =
    String.trim
      (Option.value (jstr_any [ "note"; "text"; "reason" ] input)
         ~default:"")
  in
  (* whitespace-only evidence/file/by must not satisfy the
     precise-evidence rule or pose as a distinct reviewer *)
  let evidence =
    String.trim
      (Option.value
         (jstr_any [ "evidence"; "testOutput"; "output" ] input)
         ~default:"")
  in
  let file =
    String.trim (Option.value (jstr "file" input) ~default:"")
  in
  let line = Option.value (jint "line" input) ~default:0 in
  let classification =
    match
      jstr_any [ "classification"; "failureKind"; "category" ] input
    with
    | Some raw -> (
        match lowercase (String.trim raw) with
        | "" -> ""
        | "test-error" | "test" | "test_error" -> "test-error"
        | "product-error" | "product" | "product_error" ->
            "product-error"
        | other ->
            fail
              "swarm: unknown gate classification %S (expected \
               test-error or product-error)"
              other)
    | None -> ""
  in
  let by =
    match
      Option.map String.trim
        (jstr_any [ "by"; "reviewer"; "from" ] input)
    with
    | Some by when by <> "" -> by
    | _ ->
        Option.value (jstr "sessionID" context) ~default:"coordinator"
  in
  let reassign = jbool "reassign" input = Some true in
  let plan_change =
    jbool "planChange" input = Some true
    || (match jstr_any [ "plan"; "strategy" ] input with
        | Some plan -> String.trim plan <> ""
        | None -> false)
  in
  (* A fail/changes verdict needs precise evidence --
     file/line and/or test output -- so the worker can fix
     exactly that, and a test-gate failure must classify
     test-error vs product-error. *)
  if status = "failed" || status = "changes-requested" then begin
    if evidence = "" && file = "" then
      fail
        "swarm: gate %s %s for %S needs precise evidence: pass \
         evidence/testOutput and/or file+line (what exactly failed, \
         where)"
        gate status name;
    if file <> "" && line <= 0 && evidence = "" then
      fail
        "swarm: gate %s %s for %S: file %S needs a line number (or \
         testOutput evidence)"
        gate status name file;
    if gate = "test" && classification = "" then
      fail
        "swarm: test gate %s for %S needs classification: \
         test-error (the test itself is wrong/flaky) or \
         product-error (the product code is wrong)"
        status name
  end;
  let snapshot, blocking, rounds =
    transact (fun st ->
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            let g = gate_of w gate in
            let max_rounds = st.config.gate_max_rounds in
            let loop_capped =
              max_rounds > 0 && g.gate_rounds >= max_rounds
            in
            (* Same reviewer re-reviews their own feedback
               after the fix -- until the loop cap, where
               continuing with the same reviewer and same
               plan is refused: change reviewer (reassign /
               different by) or record a plan change. *)
            (* pending is a reset, not a verdict (below): a
               coordinator resetting a failed gate must not
               need reassign below the cap while the cap
               path already allows it *)
            if
              status <> "pending" && g.gate_by <> "" && g.gate_by <> by
              && List.mem g.gate_status
                   [ "failed"; "changes-requested"; "pending" ]
              && g.gate_rounds > 0 && not reassign && not loop_capped
            then
              fail
                "swarm: gate %s for %S was last reviewed by %S \
                 (round %d); the same reviewer re-reviews after the \
                 fix -- pass by:%S, or reassign:true to change \
                 reviewer"
                gate name g.gate_by g.gate_rounds g.gate_by;
            if
              loop_capped && g.gate_by = by && not plan_change
              && status <> "pending"
            then
              fail
                "swarm: gate %s for %S hit the loop cap (%d rounds, \
                 reviewer %S): change reviewer (different by / \
                 reassign:true) or change plan (planChange:true with \
                 a new strategy in note/plan) instead of another \
                 same-reviewer round"
                gate name max_rounds by;
            g.gate_status <- status;
            g.gate_note <- note;
            (* pending is a reset of the verdict, not a new
               verdict by its actor: overwriting gate_by
               here made the loop-cap escape unreachable
               (pending by the new reviewer, then their pass
               read as another same-reviewer round at the
               cap) and broke same-reviewer re-review after
               a coordinator reset. The reviewer of record
               changes at the next verdict (reassign there),
               like reset_gates on a new run keeps
               reviewer/rounds. *)
            if not (status = "pending" && g.gate_by <> "") then
              g.gate_by <- by;
            g.gate_at <- now_ms ();
            if status = "failed" || status = "changes-requested"
            then begin
              (* a fail verdict's evidence is exactly what
                 this verdict supplied: retaining the previous
                 round's evidence/file/classification reported
                 stale failure detail as this round's *)
              g.gate_evidence <- evidence;
              g.gate_file <- file;
              g.gate_line <- line;
              g.gate_classification <- classification
            end
            else begin
              if evidence <> "" then g.gate_evidence <- evidence;
              if file <> "" then g.gate_file <- file;
              if line > 0 then g.gate_line <- line;
              if classification <> "" then
                g.gate_classification <- classification
            end;
            if status = "failed" || status = "changes-requested" then
              g.gate_rounds <- g.gate_rounds + 1;
            if status = "passed" then begin
              g.gate_run_id <- w.run_id;
              (* Approve the branch tip as it stands now:
                 committed_sha is the last auto-commit land
                 recorded and lags a manual commit made after
                 it, so preferring it recorded an approve for
                 an older tip and the next land blocked it as
                 stale-approve despite the reviewer having
                 just passed the current branch. *)
              g.gate_committed_sha <-
                (if w.branch <> "" && w.repo <> "" then
                   let code, sha =
                     run_capture (git_bin ())
                       [ "-C"; w.repo; "rev-parse"; w.branch ]
                   in
                   if code = 0 then String.trim sha
                   else w.committed_sha
                 else w.committed_sha);
              g.gate_rounds <- 0
            end;
            touch w;
            (* classification/evidence describe a fail
               verdict and stay on the record after a later
               pass (the re-review feedback history); the
               board notification for a pass/pending must not
               re-report them as this verdict's failure *)
            let failing =
              status = "failed" || status = "changes-requested"
            in
            ignore
              (append_board st ~channel:"swarm" ~kind:"gate"
                 ~text:
                   (Printf.sprintf
                      "gate %s for %s: %s by %s (round %d%s)%s" gate
                      name status by g.gate_rounds
                      (if (not failing) || g.gate_classification = ""
                       then ""
                       else ", " ^ g.gate_classification)
                      (if note = "" then "" else " (" ^ note ^ ")"))
                 ~from_:by ~to_:"coordinator" ~task_id:"" ~claim_ref:""
                 ~meta:
                   (Json.Object
                      [
                        ("worker", str name);
                        ("gate", str gate);
                        ("status", str status);
                        ("by", str by);
                        ("rounds", num g.gate_rounds);
                        ( "classification",
                          str
                            (if failing then g.gate_classification
                             else "") );
                        ( "evidence",
                          str (if failing then g.gate_evidence else "") );
                        ("file", str (if failing then g.gate_file else ""));
                        ("line", num (if failing then g.gate_line else 0));
                        ("taskRunId", num w.run_id);
                      ]));
            ( ( worker_to_json ~cfg:st.config w,
                blocking_gates st.config w,
                g.gate_rounds ),
              true ))
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("worker", snapshot);
      ("gate", str gate);
      ("status", str status);
      ("rounds", num rounds);
      ( "blockingGates",
        Json.Array
          (List.map
             (fun (gate, status, note) ->
               Json.Object
                 [
                   ("gate", str gate);
                   ("status", str status);
                   ("note", str note);
                 ])
             blocking) );
    ]

(* ---------- board / schedule ---------- *)

let board_post input =
  let text =
    match jstr_any [ "text"; "message"; "prompt" ] input with
    | Some text -> text
    | None -> fail "swarm: board post needs text"
  in
  let channel = Option.value (jstr "channel" input) ~default:"swarm" in
  let dedupe_key =
    match jstr_any [ "dedupeKey"; "idempotencyKey"; "dedupe_key" ] input with
    | Some "" -> None
    | other -> other
  in
  (* the key rides in meta.dedupeKey: a non-object meta
     cannot carry it, and replacing the caller's meta
     with just the key would silently drop their data *)
  (match (Json.find "meta" input, dedupe_key) with
   | Some (Json.Object _), _ | None, _ | _, None -> ()
   | Some _, Some _ ->
       fail
         "swarm: board.post dedupeKey needs meta to be an object \
          (or omitted); refusing to drop the non-object meta");
  let entry, duplicate =
    transact (fun st ->
        let existing =
          match dedupe_key with
          | None -> None
          | Some key ->
              List.find_opt
                (fun (entry : board_entry) ->
                  entry.channel = channel
                  && jstr "dedupeKey" entry.meta = Some key)
                st.board
        in
        match existing with
        | Some entry -> ((entry, true), false)
        | None ->
            let meta =
              match (Json.find "meta" input, dedupe_key) with
              | Some (Json.Object fields), Some key ->
                  Json.Object (("dedupeKey", str key) :: fields)
              | Some value, None -> value
              | _, Some key -> Json.Object [ ("dedupeKey", str key) ]
              | None, None -> Json.Null
            in
            let entry =
              append_board st ~channel
                ~kind:
                  (Option.value (jstr "kind" input) ~default:"message")
                ~text
                ~from_:
                  (Option.value (jstr_any [ "from"; "name" ] input)
                     ~default:"")
                ~to_:(Option.value (jstr "to" input) ~default:"")
                ~task_id:
                  (Option.value
                     (jstr_any [ "taskId"; "task_id" ] input)
                     ~default:"")
                ~claim_ref:"" ~meta
            in
            ((entry, false), true))
  in
  if duplicate then
    Json.Object
      [
        ("ok", Json.Bool true);
        ("entry", board_to_json entry);
        ("seq", num entry.seq);
        ("duplicate", Json.Bool true);
      ]
  else
  (* Mirror to the host board so subscribers (and the
     coordinator wakeup surface) see it event-driven; the
     local board log stays the plugin truth. Host absence is
     explicit in the result, not silent. *)
  let host =
    if env "OPENCODE_SWARM_BOARD_HOST" = Some "0" then
      Error "host board disabled by OPENCODE_SWARM_BOARD_HOST=0"
    else
      try
        Plugin_sdk.call_host "board.post"
          (Json.Object
             [
               ("channel", str entry.channel);
               ("kind", str entry.kind);
               ("text", str entry.text);
               ( "meta",
                 (* carry the caller's meta (dedupeKey and
                    any payload subscribers key on) into the
                    mirror; dropping it left host subscribers
                    with a stripped entry the local board
                    does not match. The routing fields below
                    are authoritative, so caller copies of
                    them do not shadow the real values. *)
                 Json.Object
                   ([
                      ("from", str entry.from_);
                      ("to", str entry.to_);
                      ("taskId", str entry.task_id);
                      ("localSeq", num entry.seq);
                    ]
                   @
                   match entry.meta with
                   | Json.Object fields ->
                       List.filter
                         (fun (key, _) ->
                           not
                             (List.mem key
                                [ "from"; "to"; "taskId"; "localSeq" ]))
                         fields
                   | Json.Null -> []
                   | other -> [ ("detail", other) ]) );
             ])
      with exn -> Error (Printexc.to_string exn)
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("entry", board_to_json entry);
      ("seq", num entry.seq);
      ( "hostBoard",
        match host with
        | Ok result -> result
        | Error message ->
            Json.Object [ ("error", str message) ] );
    ]

let sanitize_ref_component raw =
  (* Injective percent-encoding, not a lossy char map:
     mapping every unsafe byte to '-' made distinct task
     ids collide on one claim ref ("a/b", "a b" and "a-b"
     all claimed refs/claims/a-b, so the second task read
     as already claimed). Safe bytes (and a dot that is
     legal where it stands) pass through unchanged, so
     ordinary ids keep their existing refs; everything
     else -- including '%' itself and a leading/trailing/
     doubled dot or the dot of a ".lock" suffix, which a
     git ref component forbids -- encodes as %XX. *)
  let len = String.length raw in
  let buf = Buffer.create (len + 8) in
  String.iteri
    (fun i c ->
      let safe =
        (c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c = '-' || c = '_'
        || (c = '.' && i > 0 && raw.[i - 1] <> '.'
            && i + 1 < len
            && not
                 (i + 5 = len
                 && String.sub raw i 5 = ".lock"))
      in
      if safe then Buffer.add_char buf c
      else
        Buffer.add_string buf
          (Printf.sprintf "%%%02X" (Char.code c)))
    raw;
  let mapped = Buffer.contents buf in
  if mapped = "" then
    fail "swarm: invalid task id %S for a claim ref" raw;
  mapped

(* Claim: board record + git claim ref refs/claims/<taskId>
   created with an empty old-value, so git itself rejects
   a second claim (two coordinators cannot double-claim).
   Without a git repo the board check alone decides and
   claimRef is empty, source says which. *)
let board_claim input context =
  let task_id =
    match
      Option.map String.trim (jstr_any [ "taskId"; "task_id"; "id" ] input)
    with
    | Some value when value <> "" -> value
    | _ -> fail "swarm: board claim needs taskId"
  in
  let claimant =
    Option.value (jstr_any [ "from"; "name"; "worker" ] input) ~default:""
  in
  let existing =
    transact (fun st ->
        ( List.find_opt
            (fun (entry : board_entry) ->
              entry.kind = "claim" && entry.task_id = task_id)
            st.board,
          false ))
  in
  (match existing with
   | Some entry ->
       fail
         "swarm: task %S is already claimed by %S (board seq %d%s)"
         task_id entry.from_ entry.seq
         (if entry.claim_ref <> "" then ", ref " ^ entry.claim_ref
          else "")
   | None -> ());
  let dir = resolve_dir input context in
  let explicit_repo =
    jstr_any [ "repo"; "directory"; "workspace" ] input <> None
  in
  let claim_ref, source =
    match git_toplevel dir with
    | Error message ->
        if explicit_repo then raise (Swarm_error message)
        else ("", "board")
    | Ok repo ->
        let ref_name = "refs/claims/" ^ sanitize_ref_component task_id in
        let code, head =
          run_capture (git_bin ()) [ "-C"; repo; "rev-parse"; "HEAD" ]
        in
        if code <> 0 then
          fail "swarm: cannot claim %S: git rev-parse HEAD failed: %s"
            task_id head;
        let code, output =
          run_capture (git_bin ())
            [ "-C"; repo; "update-ref"; ref_name; head; "" ]
        in
        if code <> 0 then
          fail
            "swarm: task %S is already claimed (git ref %s exists; \
             update-ref said: %s)"
            task_id ref_name output;
        (ref_name, "git")
  in
  let entry =
    transact (fun st ->
        (* re-check under the lock: the git ref is the
           cross-coordinator guard, this closes the
           board-only race *)
        (match
           List.find_opt
             (fun (entry : board_entry) ->
               entry.kind = "claim" && entry.task_id = task_id)
             st.board
         with
         | Some entry ->
             fail "swarm: task %S is already claimed by %S (board seq %d)"
               task_id entry.from_ entry.seq
         | None -> ());
        let entry =
          append_board st
            ~channel:
              (Option.value (jstr "channel" input) ~default:"swarm")
            ~kind:"claim"
            ~text:
              (Option.value (jstr_any [ "text"; "message" ] input)
                 ~default:("claimed " ^ task_id))
            ~from_:claimant ~to_:"" ~task_id ~claim_ref
            ~meta:
              (match Json.find "meta" input with
               | Some value -> value
               | None -> Json.Null)
        in
        (entry, true))
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("entry", board_to_json entry);
      ("taskId", str task_id);
      ("claimRef", str claim_ref);
      ("source", str source);
    ]

let board_review input =
  let task_id =
    Option.value (jstr_any [ "taskId"; "task_id"; "id" ] input) ~default:""
  in
  let verdict =
    match
      Option.value (jstr "verdict" input) ~default:"comment"
      |> lowercase
    with
    | "approve" | "approved" | "pass" -> "approve"
    | "reject" | "rejected" | "fail" -> "reject"
    | "changes" | "changes-requested" | "request-changes" -> "changes"
    | "comment" -> "comment"
    | other ->
        fail
          "swarm: unknown review verdict %S (expected approve, reject, \
           changes or comment)"
          other
  in
  let entry =
    transact (fun st ->
        let entry =
          append_board st
            ~channel:
              (Option.value (jstr "channel" input) ~default:"swarm")
            ~kind:"review"
            ~text:
              (Option.value (jstr_any [ "text"; "message" ] input)
                 ~default:verdict)
            ~from_:
              (Option.value (jstr_any [ "from"; "name" ] input) ~default:"")
            ~to_:(Option.value (jstr "to" input) ~default:"")
            ~task_id ~claim_ref:""
            ~meta:
              (Json.Object
                 [
                   ("verdict", str verdict);
                   ( "detail",
                     match Json.find "meta" input with
                     | Some value -> value
                     | None -> Json.Null );
                 ])
        in
        (entry, true))
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("entry", board_to_json entry);
      ("verdict", str verdict);
    ]

(* board.list: tail by default; with sinceSeq (aliases
   since/afterSeq) it is an incremental cursor for
   notification polling -- only entries with seq > since,
   oldest first up to limit, plus nextSince to pass back
   and hasMore. A poller that stores nextSince never sees
   the same notification twice; seq is monotonic across
   board trims, and gapPossible flags a cursor older than
   the retained board (entries may have been trimmed). *)
let board_list input =
  let limit =
    max 1 (Option.value (jint "limit" input) ~default:50)
  in
  let channel = jstr "channel" input in
  let kind = jstr "kind" input in
  let since =
    match jint "sinceSeq" input with
    | Some _ as value -> value
    | None -> (
        match jint "since" input with
        | Some _ as value -> value
        | None -> jint "afterSeq" input)
  in
  let entries, total, latest, has_more, gap_possible =
    transact (fun st ->
        let filtered =
          List.filter
            (fun (entry : board_entry) ->
              (match channel with
               | Some channel -> entry.channel = channel
               | None -> true)
              && match kind with
                 | Some kind -> entry.kind = kind
                 | None -> true)
            st.board
        in
        let total = List.length filtered in
        let latest =
          List.fold_left (fun acc (e : board_entry) -> max acc e.seq) 0
            filtered
        in
        let page, has_more =
          match since with
          | Some since ->
              let unseen =
                List.filter (fun (e : board_entry) -> e.seq > since) filtered
              in
              ( List.filteri (fun index _ -> index < limit) unseen,
                List.length unseen > limit )
          | None ->
              ( (if total <= limit then filtered
                 else
                   List.filteri
                     (fun index _ -> index >= total - limit)
                     filtered),
                false )
        in
        let oldest =
          match st.board with
          | first :: _ -> first.seq
          | [] -> 0
        in
        let gap_possible =
          match since with
          | Some since -> oldest > 0 && since < oldest - 1
          | None -> false
        in
        ((page, total, latest, has_more, gap_possible), false))
  in
  let next_since =
    match List.rev entries with
    | last :: _ -> last.seq
    | [] -> Option.value since ~default:latest
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("entries", Json.Array (List.map board_to_json entries));
      ("total", num total);
      ("latestSeq", num latest);
      ("nextSince", num next_since);
      ("hasMore", Json.Bool has_more);
      ("gapPossible", Json.Bool gap_possible);
    ]

(* ---------- land: auto-commit + merge (agy land.sh
   semantics, in-plugin: one landing at a time under a
   merge lock, conflict aborts cleanly and is reported,
   never a half-merged main worktree) ---------- *)

let git dir args = run_capture (git_bin ()) ("-C" :: dir :: args)

let git_identity_args dir =
  let code, email = git dir [ "config"; "user.email" ] in
  if code = 0 && String.trim email <> "" then []
  else [ "-c"; "user.name=swarm"; "-c"; "user.email=swarm@localhost" ]

(* Commit everything in a worker worktree. Returns
   (sha option, note): None sha = clean tree, nothing to
   commit. *)
let commit_worktree ~name ~worktree ~message =
  let code, status = git worktree [ "status"; "--porcelain" ] in
  if code <> 0 then
    fail "swarm: git status failed in %s: %s" worktree status;
  if String.trim status = "" then (None, "clean")
  else begin
    let code, output = git worktree [ "add"; "-A" ] in
    if code <> 0 then fail "swarm: git add failed in %s: %s" worktree output;
    refuse_staged_sensitive worktree;
    (* nothing staged (e.g. only ignored/unstaged noise,
       or a concurrent auto-commit just took it): not an
       error, the branch tip is the commit *)
    let staged_code, _ = git worktree [ "diff"; "--cached"; "--quiet" ] in
    if staged_code = 0 then (None, "clean")
    else begin
      let code, output =
        run_capture (git_bin ())
          (git_identity_args worktree
          @ [ "-C"; worktree; "commit"; "-m"; message ])
      in
      if code <> 0 then begin
        (* scheduler auto-commit may have committed the
           same tree between our status and commit *)
        let _, status = git worktree [ "status"; "--porcelain" ] in
        if String.trim status <> "" then
          fail "swarm: git commit failed for worker %S in %s: %s" name
            worktree output
      end;
      let _, sha = git worktree [ "rev-parse"; "HEAD" ] in
      (Some (String.trim sha), "committed")
    end
  end

let auto_commit_inflight : (string, unit) Hashtbl.t = Hashtbl.create 16
let auto_commit_mutex = Mutex.create ()

(* Worker finished done in its own worktree branch: commit
   its output so land is a plain merge and nothing sits
   uncommitted on the branch (real-use gap). Runs outside
   the state lock; once per worker via committedSha. *)
let auto_commit_worker ?expected_run name =
  let target =
    transact (fun st ->
        match find_worker st name with
        | Some w
          when w.state = "done" && w.branch <> ""
               && w.committed_sha = "" && w.land_status <> "landed"
               && w.land_status <> "commit-error"
               && (match expected_run with
                   | Some run_id -> run_id = w.run_id
                   | None -> true) ->
            (Some (w.worktree, w.branch, w.task, w.run_id), false)
        | _ -> (None, false))
  in
  match target with
  | None -> ()
  | Some (worktree, branch, task, run_id) ->
      (* inflight claim is per run: a stale auto-commit
         for run N must not block (or write back into)
         run N+1 of the same worker *)
      let claim_key = Printf.sprintf "%s#%d" name run_id in
      let claimed =
        Mutex.lock auto_commit_mutex;
        let fresh = not (Hashtbl.mem auto_commit_inflight claim_key) in
        if fresh then Hashtbl.replace auto_commit_inflight claim_key ();
        Mutex.unlock auto_commit_mutex;
        fresh
      in
      if claimed then
        Fun.protect
          ~finally:(fun () ->
            Mutex.lock auto_commit_mutex;
            Hashtbl.remove auto_commit_inflight claim_key;
            Mutex.unlock auto_commit_mutex)
          (fun () ->
            try
              let sha, _note =
                commit_worktree ~name ~worktree
                  ~message:
                    (Printf.sprintf "swarm: %s%s" name
                       (let subject = commit_subject task 72 in
                        if subject = "" then "" else ": " ^ subject))
              in
              transact (fun st ->
                  match find_worker st name with
                  | Some w when w.run_id = run_id && w.state = "done" ->
                      (match sha with
                       | Some sha ->
                           w.committed_sha <- sha;
                           if w.land_status = "" then
                             w.land_status <- "committed"
                       | None ->
                           (* clean branch tip is the commit *)
                           let _, tip =
                             git worktree [ "rev-parse"; "HEAD" ]
                           in
                           w.committed_sha <- String.trim tip;
                           if w.land_status = "" then
                             w.land_status <- "committed");
                      touch w;
                      ignore
                        (append_board st ~channel:"swarm" ~kind:"committed"
                           ~text:
                             (Printf.sprintf
                                "worker %s committed %s on %s" name
                                w.committed_sha branch)
                           ~from_:name ~to_:"coordinator" ~task_id:""
                           ~claim_ref:""
                           ~meta:
                             (Json.Object
                                [
                                  ("worker", str name);
                                  ("taskRunId", num run_id);
                                ]));
                      ((), true)
                  | _ -> ((), false))
            with Swarm_error message ->
              ignore
                (with_state (fun st ->
                     match find_worker st name with
                     | Some w when w.run_id = run_id ->
                         (* mark it: tick re-collects every done
                            worker with no committedSha, so an
                            unmarked failure (sensitive file,
                            git error) retried and re-posted
                            commit-error on every tick/tool
                            call forever. Land still commits
                            directly once the cause is fixed;
                            a new run clears the mark. *)
                         if w.state = "done" then
                           w.land_status <- "commit-error";
                         touch w;
                         ignore
                           (append_board st ~channel:"swarm"
                              ~kind:"commit-error" ~text:message
                              ~from_:name ~to_:"coordinator" ~task_id:""
                              ~claim_ref:""
                              ~meta:
                                (Json.Object
                                   [
                                     ("worker", str name);
                                     ("taskRunId", num run_id);
                                   ]));
                         ((), true)
                     | _ -> ((), false))))

let land_bool input names default =
  match List.find_map (fun name -> jbool name input) names with
  | Some value -> value
  | None -> default

(* Porcelain lines that block a land. ignoreUntracked
   drops "??" lines (main-worktree untracked files only;
   the worker worktree still commits everything, new
   files included). *)
let blocking_dirty_lines status ignore_untracked =
  String.split_on_char '\n' status
  |> List.filter (fun line -> String.trim line <> "")
  |> List.filter (fun line ->
         not
           (ignore_untracked && String.length line >= 2
            && String.sub line 0 2 = "??"))

let add_json_fields json fields =
  match json with
  | Json.Object existing -> Json.Object (existing @ fields)
  | other -> other

let land_snapshot name =
  refresh_host_workers ~only:name ();
  transact (fun st ->
      let dirty = refresh_all_local st in
      match find_worker st name with
      | None -> fail "swarm: no worker named %S" name
      | Some w ->
          ( ( w.repo,
              w.worktree,
              w.branch,
              w.state,
              w.isolation,
              w.run_id,
              w.land_status,
              w.landed_sha,
              w.landed_target,
              blocking_gates st.config w
              @ (if
                   st.config.require_audit && w.ceremony <> "light"
                   && (w.files_scope <> [] || w.fixed_slot > 0)
                   && not
                        (w.audit_status = "passed"
                        && w.audit_run_id = w.run_id)
                 then
                   [
                     ( "audit",
                       (if w.audit_status = "" then "pending"
                        else w.audit_status),
                       "coordinator independent audit must pass before                         land (audit.run); branch stays isolated" );
                   ]
                 else []) ),
            dirty ))

(* done lands; a retired worker's branch still lands
   (retire-before-land must not strand the work -- the
   branch and, unless removed, the worktree are kept
   until land); force:true also lands error/killed/idle.
   queued/running/creating never land. *)
let landable_state force state =
  state = "done" || state = "retired"
  || (force && List.mem state [ "error"; "killed"; "idle" ])

(* Format-only target validation (no repo needed): the
   alreadyLanded and precheck paths must apply it too --
   they used the requested target as a rev for
   merge-base --is-ancestor and then as a push refspec,
   so target:"HEAD" (or "main~0") reported alreadyLanded
   for a non-branch and push:true pushed whatever HEAD
   named instead of the landed branch. *)
let valid_land_target_name target =
  target <> "" && target <> "HEAD" && target.[0] <> '-'
  && fst
       (run_capture (git_bin ())
          [ "check-ref-format"; "refs/heads/" ^ target ])
     = 0

let validate_land_target_name target =
  (* target reaches git checkout/push/merge-tree as an
     argv word: "-f" would force-checkout the current
     branch and merge into it while reporting target
     "-f"; an invalid ref fails deep inside git *)
  if not (valid_land_target_name target) then
    fail "swarm: invalid land target branch %S" target

(* Format-valid is not a local branch: a tag or a
   remote-tracking name ("v1", "origin/main") passes
   check-ref-format, and [git checkout] of it detaches
   HEAD -- the merge then lands on no branch at all while
   land reports landed into that target (and cleanup may
   delete the worker branch, stranding the merge on the
   reflog). An explicit target must name an existing
   local branch. Skipped when [repo] is not a git repo:
   the nothing-to-land path names a target against a
   shared non-git directory, and real land git ops report
   that failure themselves. *)
let require_land_target_branch repo target =
  if
    repo <> ""
    && fst (git repo [ "rev-parse"; "--git-dir" ]) = 0
    && fst
         (git repo
            [ "rev-parse"; "--verify"; "--quiet"; "refs/heads/" ^ target ])
       <> 0
  then
    fail
      "swarm: land target %S is not an existing local branch in %s \
       (a tag or remote-tracking ref would detach HEAD)"
      target repo

let land_target input repo =
  match jstr_any [ "target"; "targetBranch"; "into" ] input with
  | Some target ->
      validate_land_target_name target;
      require_land_target_branch repo target;
      target
  | None ->
      let code, current = git repo [ "symbolic-ref"; "--short"; "HEAD" ] in
      if code <> 0 then
        fail
          "swarm: land needs a target branch (repo %s is on a \
           detached HEAD)"
          repo;
      String.trim current

(* Commit the worker worktree if it still exists. A
   retired worker whose worktree was removed lands from
   its branch tip alone. *)
let land_commit_worker input name repo worktree branch state run_id =
  ignore input;
  if Sys.file_exists worktree then begin
    if state = "done" then auto_commit_worker ~expected_run:run_id name;
    let commit_sha, _ =
      commit_worktree ~name ~worktree
        ~message:(Printf.sprintf "swarm: %s (land)" name)
    in
    commit_sha
  end
  else
    let code, _ =
      git repo [ "rev-parse"; "--verify"; "--quiet"; branch ]
    in
    if code <> 0 then
      fail
        "swarm: cannot land %S: worktree %s is gone and branch %s \
         does not exist in %s"
        name worktree branch repo
    else None

(* Gate approve applies to a commit: the branch tip being
   landed, however it got there (land auto-commit, the
   done auto-commit, or a manual commit after approve).
   Checking only land's own new commit let an approve
   recorded before the done auto-commit sail through. *)
let gate_tip_blocking name repo branch commit_sha =
  let tip =
    match commit_sha with
    | Some sha -> sha
    | None ->
        let code, sha = git repo [ "rev-parse"; "--verify"; branch ] in
        if code = 0 then String.trim sha else ""
  in
  if tip = "" then ([], tip)
  else
    let blocking =
      transact (fun st ->
          match find_worker st name with
          | Some w -> (blocking_gates ~current_sha:tip st.config w, false)
          | None -> ([], false))
    in
    (blocking, tip)

(* Run-guarded: a gate-blocked land recording its tip must
   not stamp the old run's sha onto a worker redispatched
   meanwhile (begin_run cleared it; a stale committedSha
   suppresses the new run's done auto-commit and poisons
   its gate approve). *)
(* Record the branch tip a land/precheck actually saw.
   A successful direct commit here also clears a stale
   commit-error mark (auto-commit failed earlier, the cause
   was fixed, land committed): without this the worker kept
   reporting commit-error after its work was committed --
   and after a gate-blocked land, forever. *)
let record_committed_sha name ~run_id sha =
  if sha <> "" then
    transact (fun st ->
        match find_worker st name with
        | Some w when w.run_id = run_id ->
            w.committed_sha <- sha;
            if w.land_status = "" || w.land_status = "commit-error"
            then w.land_status <- "committed";
            touch w;
            ((), true)
        | _ -> ((), false))

(* Post-land cleanup (worktree remove + branch delete)
   under the state lock, with the still-this-run check in
   the same transaction: checking first and removing after
   left a window where a redispatch (autoRetire:false, same
   worktree/branch, new run) started and then had its
   worktree removed / branch deleted under it. A redispatch
   now waits for the lock and finds the cleanup done (its
   own start then fails on the missing worktree instead of
   running in a deleted one). Returns (worktree_removed,
   branch_deleted, warning). *)
let land_cleanup_remove ~name ~run_id ~repo ~worktree ~branch
    ~remove_worktree_opt ~delete_branch_opt =
  transact (fun st ->
      match find_worker st name with
      | Some w when w.run_id = run_id && w.land_status = "landed" ->
          let warning = ref "" in
          let worktree_removed = ref false in
          let branch_deleted = ref false in
          (try
             if remove_worktree_opt then begin
               let w =
                 remove_worker_worktree ~repo ~worktree ~force:false
                   ~land_status:"landed"
               in
               if w = "" then
                 worktree_removed := not (Sys.file_exists worktree)
               else warning := w
             end;
             if delete_branch_opt && branch <> "" then
               if Sys.file_exists worktree then
                 warning :=
                   !warning
                   ^ Printf.sprintf
                       " branch %s kept: worktree %s still exists"
                       branch worktree
               else if
                 fst
                   (git repo
                      [ "rev-parse"; "--verify"; "--quiet"; branch ])
                 = 0
               then begin
                 let code, output =
                   git repo [ "branch"; "-d"; branch ]
                 in
                 if code = 0 then branch_deleted := true
                 else
                   warning :=
                     !warning
                     ^ Printf.sprintf " branch %s kept: %s" branch
                         output
               end
           with exn ->
             warning :=
               !warning
               ^ Printf.sprintf " cleanup failed: %s"
                   (Printexc.to_string exn));
          ((true, !worktree_removed, !branch_deleted, !warning), false)
      | _ -> ((false, false, false, ""), false))

(* Work added after a land (branch commits past the landed
   merge, or uncommitted changes in the kept worktree) is
   NOT landed, however the record reads: reporting
   alreadyLanded for it stranded the new commits behind a
   landed:true result with no warning (autoRetire:false
   re-land). Such a worker re-lands as a fresh merge, like
   naming a target that lacks the merge. A dirty shared
   worktree (worktree = repo) is main-worktree dirt, not
   worker work. *)
let landed_new_work ~repo ~worktree ~branch ~landed_sha =
  branch <> "" && repo <> ""
  && fst (git repo [ "rev-parse"; "--verify"; "--quiet"; branch ]) = 0
  && (landed_sha = ""
      || fst
           (git repo
              [ "merge-base"; "--is-ancestor"; branch; landed_sha ])
         <> 0
      || (worktree <> "" && worktree <> repo
          && Sys.file_exists worktree && worktree_dirty worktree))

let land_one input name =
  let force = jbool "force" input = Some true in
  let ignore_untracked =
    land_bool input [ "ignoreUntracked"; "ignore_untracked" ] false
  in
  let stash_dirty = land_bool input [ "stash"; "stashDirty" ] false in
  let auto_retire = land_bool input [ "autoRetire" ] true in
  let remove_worktree_opt =
    land_bool input [ "removeWorktree" ] auto_retire
  in
  let delete_branch_opt = land_bool input [ "deleteBranch" ] auto_retire in
  let ( w_repo,
        w_worktree,
        w_branch,
        w_state,
        w_isolation,
        w_run_id,
        w_land_status,
        w_landed_sha,
        w_landed_target,
        w_blocking_gates ) =
    land_snapshot name
  in
  (* alreadyLanded is per-target: landed into main does not
     mean landed into a different requested target. Naming
     another target that does not contain the landed merge
     is a fresh merge of the (kept) branch; if cleanup
     already deleted the branch it is an explicit error,
     never a false landed:true for that target. *)
  let requested_target = jstr_any [ "target"; "targetBranch"; "into" ] input in
  (match requested_target with
   | Some target ->
       validate_land_target_name target;
       require_land_target_branch w_repo target
   | None -> ());
  let branch_exists =
    w_branch <> "" && w_repo <> ""
    && fst (git w_repo [ "rev-parse"; "--verify"; "--quiet"; w_branch ]) = 0
  in
  let landed_in_requested =
    match requested_target with
    | None -> true
    | Some target ->
        w_landed_sha <> ""
        && fst
             (git w_repo
                [ "merge-base"; "--is-ancestor"; w_landed_sha; target ])
           = 0
  in
  let reland_other_target =
    w_land_status = "landed" && requested_target <> None
    && not landed_in_requested
  in
  let reland_new_work =
    w_land_status = "landed"
    && landed_new_work ~repo:w_repo ~worktree:w_worktree
         ~branch:w_branch ~landed_sha:w_landed_sha
  in
  if reland_other_target && not branch_exists then
    fail
      "swarm: worker %S already landed into %s as %s, but that merge        is not in target %S and branch %s no longer exists to merge;        merge/cherry-pick %s into %S manually"
      name
      (if w_landed_target = "" then "its original target"
       else w_landed_target)
      w_landed_sha
      (Option.value requested_target ~default:"")
      w_branch w_landed_sha
      (Option.value requested_target ~default:"");
  if w_land_status = "landed" && not reland_other_target && not reland_new_work then begin
    (* Idempotent: no second merge, no duplicate board
       notification. But a first land whose verification
       failed (worktree dirty / branch advanced after the
       merge) kept the worker unretired with worktree and
       branch, and a land with autoRetire:false kept them
       on purpose: a re-land that asks for cleanup must
       be able to finish it once verification passes now,
       instead of alreadyLanded dead-ending the cleanup
       forever. New post-land work (dirty worktree, branch
       commits past the landed sha) still blocks it. *)
    let cleanup_requested =
      auto_retire || remove_worktree_opt || delete_branch_opt
    in
    let ancestor_ok =
      (not branch_exists)
      || w_landed_sha <> ""
         && fst
              (git w_repo
                 [ "merge-base"; "--is-ancestor"; w_branch; w_landed_sha ])
            = 0
    in
    let worktree_clean =
      (not (Sys.file_exists w_worktree)) || not (worktree_dirty w_worktree)
    in
    let verified = ancestor_ok && worktree_clean in
    let retired = ref (w_state = "retired") in
    let worktree_removed = ref false in
    let branch_deleted = ref false in
    let cleanup_warning = ref "" in
    (* The snapshot is stale by the git checks above: a
       redispatch in between (new run clears land_status,
       same worktree/branch) must not have its worktree
       removed or branch deleted by this cleanup. *)
    let still_ours =
      transact (fun st ->
          ( (match find_worker st name with
             | Some w ->
                 w.run_id = w_run_id && w.land_status = "landed"
             | None -> false),
            false ))
    in
    if cleanup_requested && verified && not still_ours then
      cleanup_warning :=
        "worker changed since the landed snapshot (redispatched?); \
         worktree and branch kept"
    else if cleanup_requested && verified then begin
      if auto_retire && not !retired then
        transact (fun st ->
            match find_worker st name with
            | Some w
              when w.run_id = w_run_id && w.land_status = "landed" ->
                w.state <- "retired";
                retired := true;
                if w.finished_at = None then
                  w.finished_at <- Some (now_ms ());
                if not (List.mem name st.retired_names) then
                  st.retired_names <- st.retired_names @ [ name ];
                touch w;
                ((), true)
            | _ -> ((), false));
      if auto_retire && not !retired then
        cleanup_warning :=
          "worker changed during cleanup (redispatched?); worktree \
           and branch kept"
      else begin
        (* check + remove atomically under the state lock:
           a redispatch after the still_ours check above
           (only possible unretired, autoRetire:false) must
           not lose its worktree/branch to this cleanup *)
        let ours, removed, deleted, warning =
          land_cleanup_remove ~name ~run_id:w_run_id ~repo:w_repo
            ~worktree:w_worktree ~branch:w_branch ~remove_worktree_opt
            ~delete_branch_opt
        in
        if not ours then
          cleanup_warning :=
            "worker changed during cleanup (redispatched?); worktree \
             and branch kept"
        else begin
          worktree_removed := removed;
          branch_deleted := deleted;
          cleanup_warning := warning
        end
      end
    end
    else if cleanup_requested && not verified then
      cleanup_warning :=
        Printf.sprintf
          "already landed but cleanup verification failed (branch \
           ancestor of landed sha: %s, worker worktree clean: %s); \
           worker, worktree and branch kept"
          (if ancestor_ok then "yes" else "no")
          (if worktree_clean then "yes" else "no");
    let push_note =
      if jbool "push" input <> Some true then ""
      else
        let push_target =
          match requested_target with
          | Some target -> target
          | None when w_landed_target <> "" -> w_landed_target
          (* legacy record, original target unknown: pushing
             the currently checked-out branch could push a
             branch the land never went into *)
          | None -> ""
        in
        if push_target = "" then
          "push skipped: original landed target unknown"
        else if not (valid_land_target_name push_target) then
          (* a stored landedTarget is state-file data: never
             hand an unvalidated word ("-f", "HEAD") to
             git push as a refspec/option *)
          "push skipped: stored landed target is not a valid branch name"
        else
          let code, output = git w_repo [ "push"; "origin"; push_target ] in
          if code = 0 then "pushed origin/" ^ push_target
          else "push failed: " ^ output
    in
    Json.Object
      [
        ("name", str name);
        ("landed", Json.Bool true);
        ("alreadyLanded", Json.Bool true);
        ("landStatus", str "landed");
        ("branch", str w_branch);
        ( "target",
          str
            (match requested_target with
             | Some target -> target
             | None -> w_landed_target) );
        ("landedSha", str w_landed_sha);
        ("verified", Json.Bool verified);
        ("retired", Json.Bool !retired);
        ("worktreeRemoved", Json.Bool !worktree_removed);
        ("branchDeleted", Json.Bool !branch_deleted);
        ("cleanupWarning", str !cleanup_warning);
        ( "note",
          str
            (if push_note = "" then "already landed; nothing re-merged"
             else "already landed; nothing re-merged; " ^ push_note) );
      ]
  end
  else if not (landable_state force w_state) then
    (fail
      "swarm: worker %S is %s, not done; land refused (wait for it \
       to finish%s)"
      name w_state
      (if List.mem w_state [ "error"; "killed"; "idle" ] then
         ", or pass force:true to land its branch anyway"
       else "") : Json.t)
  else if w_blocking_gates <> [] then
    (fail "%s" (gate_block_message name w_blocking_gates) : Json.t)
  else if w_branch = "" then begin
    transact (fun st ->
        match find_worker st name with
        | Some w when w.run_id = w_run_id ->
            w.land_status <- "nothing-to-land";
            touch w;
            ((), true)
        | _ -> ((), false));
    Json.Object
      [
        ("name", str name);
        ("landed", Json.Bool false);
        ("landStatus", str "nothing-to-land");
        ( "note",
          str
            (Printf.sprintf
               "worker ran %s in %s (no branch); its files are already \
                in that directory, nothing to merge"
               (if w_isolation = "" then "shared" else w_isolation)
               w_worktree) );
      ]
  end
  else begin
    (* auto-commit first, outside the merge lock *)
    let commit_sha =
      land_commit_worker input name w_repo w_worktree w_branch w_state
        w_run_id
    in
    (* re-check gates against the branch tip actually
       being landed: new commits after an approve (whoever
       made them) clear that approve *)
    let blocking, tip =
      gate_tip_blocking name w_repo w_branch commit_sha
    in
    (* record the tip either way: re-review must pass
       against it, not the stale sha, and a merge that
       fails later still leaves an accurate committedSha *)
    record_committed_sha name ~run_id:w_run_id tip;
    if blocking <> [] then
      fail "%s" (gate_block_message name blocking);
    let target = land_target input w_repo in
    (* merge lock, one landing at a time (land.sh) *)
    let _, git_dir = git w_repo [ "rev-parse"; "--git-common-dir" ] in
    let git_dir =
      let git_dir = String.trim git_dir in
      if Filename.is_relative git_dir then Filename.concat w_repo git_dir
      else git_dir
    in
    let lock_fd =
      Unix.openfile
        (Filename.concat git_dir "swarm-land.lock")
        [ Unix.O_CREAT; Unix.O_RDWR ]
        0o644
    in
    Fun.protect
      ~finally:(fun () ->
        (try Unix.lockf lock_fd Unix.F_ULOCK 0 with _ -> ());
        try Unix.close lock_fd with _ -> ())
      (fun () ->
        let deadline = Unix.gettimeofday () +. 20.0 in
        let rec acquire () =
          match Unix.lockf lock_fd Unix.F_TLOCK 0 with
          | () -> ()
          | exception Unix.Unix_error _ ->
              if Unix.gettimeofday () >= deadline then
                fail "swarm: merge lock busy for %s; retry land" w_repo;
              sleep_ms 100;
              acquire ()
        in
        acquire ();
        (* recheck under the merge lock: the worker may
           have been redispatched (new run) or queued
           while this land waited for the lock / committed *)
        let current_state, current_run, current_land =
          transact (fun st ->
              match find_worker st name with
              | None -> fail "swarm: no worker named %S" name
              | Some w -> ((w.state, w.run_id, w.land_status), false))
        in
        if current_land = "landed" && not reland_other_target && not reland_new_work then
          Json.Object
            [
              ("name", str name);
              ("landed", Json.Bool true);
              ("alreadyLanded", Json.Bool true);
              ("landStatus", str "landed");
              ("branch", str w_branch);
              ("target", str target);
            ]
        else begin
          if current_run <> w_run_id || not (landable_state force current_state)
          then
            fail
              "swarm: worker %S changed during land (now %s, run %d; \
               was %s, run %d); land refused, retry when it is done"
              name current_state current_run w_state w_run_id;
          (* gates rechecked under the lock too: a verdict
             flipped to failed, or a new commit on the
             branch, while this land waited for the lock
             must not merge on the pre-lock approve *)
          let blocking_gates, tip =
            gate_tip_blocking name w_repo w_branch None
          in
          record_committed_sha name ~run_id:w_run_id tip;
          if blocking_gates <> [] then
            fail "%s" (gate_block_message name blocking_gates);
          (* main worktree dirt: refuse by default;
             ignoreUntracked ignores ?? lines; stash:true
             stashes the blocking dirt (untracked too,
             unless ignoreUntracked) and pops it back after
             the merge whatever happens -- a failed pop
             keeps the stash and is reported, never lost *)
          let code, status = git w_repo [ "status"; "--porcelain" ] in
          if code <> 0 then
            fail "swarm: git status failed in %s: %s" w_repo status;
          let blocking = blocking_dirty_lines status ignore_untracked in
          (* the dirt belongs to the branch checked out now:
             when land switches to a different target, the
             stash must pop back on this ref, not silently
             apply onto the target branch *)
          let original_ref =
            let code, current =
              git w_repo [ "symbolic-ref"; "--short"; "HEAD" ]
            in
            if code = 0 then String.trim current
            else
              let _, sha = git w_repo [ "rev-parse"; "HEAD" ] in
              String.trim sha
          in
          let stashed = ref false in
          let stash_message = ref "" in
          let restore_stash result =
            if not !stashed then result
            else begin
              stashed := false;
              let _, current =
                git w_repo [ "symbolic-ref"; "--short"; "HEAD" ]
              in
              let checkout_error =
                if
                  original_ref = ""
                  || String.trim current = original_ref
                then None
                else
                  let code, output =
                    git w_repo [ "checkout"; original_ref ]
                  in
                  if code = 0 then None else Some output
              in
              match checkout_error with
              | Some output ->
                  add_json_fields result
                    [
                      ("stashRestored", Json.Bool false);
                      ( "stashRestoreError",
                        str
                          (Printf.sprintf
                             "cannot return to %s to restore the \
                              stash (%s); your changes are kept in \
                              the stash (git stash list)"
                             original_ref output) );
                    ]
              | None ->
                  (* Pop OUR stash entry, found by its unique
                     message -- never a bare [stash pop]: a
                     stash pushed by the user (or another
                     tool) while the merge ran would otherwise
                     be popped onto the target in its place,
                     and ours left behind. *)
                  let _, listing =
                    git w_repo
                      [ "stash"; "list"; "--format=%gd%x09%s" ]
                  in
                  let entry =
                    String.split_on_char '\n' listing
                    |> List.find_map (fun line ->
                           match String.index_opt line '\t' with
                           | Some tab
                             (* subject is "On <branch>: <message>":
                                suffix, not substring -- another
                                entry whose timestamp merely starts
                                with ours contains it too and, listed
                                newer-first, would be popped instead *)
                             when String.ends_with
                                    ~suffix:!stash_message
                                    (String.sub line (tab + 1)
                                       (String.length line - tab - 1)) ->
                               Some (String.sub line 0 tab)
                           | _ -> None)
                  in
                  let code, output =
                    match entry with
                    | Some ref_ -> git w_repo [ "stash"; "pop"; ref_ ]
                    | None ->
                        ( 1,
                          "stash entry " ^ !stash_message
                          ^ " not found in git stash list" )
                  in
                  if code = 0 then
                    add_json_fields result
                      [ ("stashRestored", Json.Bool true) ]
                  else
                    add_json_fields result
                      [
                        ("stashRestored", Json.Bool false);
                        ( "stashRestoreError",
                          str
                            (Printf.sprintf
                               "git stash pop failed; your changes \
                                are kept in the stash (git stash \
                                list): %s"
                               output) );
                      ]
            end
          in
          if blocking <> [] && not stash_dirty then
            fail
              "swarm: cannot land %S: main worktree %s is dirty \
               (commit or stash first, or pass stash:true%s):\n%s"
              name w_repo
              (if ignore_untracked then ""
               else ", or ignoreUntracked:true for untracked files")
              (String.concat "\n" blocking);
          if blocking <> [] && stash_dirty then begin
            stash_message :=
              Printf.sprintf "swarm-land %s run %d %d" name w_run_id
                (now_ms ());
            let args =
              [ "stash"; "push" ]
              @ (if ignore_untracked then [] else [ "-u" ])
              @ [ "-m"; !stash_message ]
            in
            let code, output = git w_repo args in
            if code <> 0 then
              fail "swarm: git stash failed in %s: %s" w_repo output;
            (* from here the dirt lives in the stash: every
               exit path must pop it back or say where it is *)
            stashed := true;
            let _, after = git w_repo [ "status"; "--porcelain" ] in
            if blocking_dirty_lines after ignore_untracked <> [] then begin
              let restored =
                restore_stash (Json.Object [ ("name", str name) ])
              in
              fail
                "swarm: main worktree %s still dirty after stash:\n%s%s"
                w_repo after
                (match jstr "stashRestoreError" restored with
                 | Some error -> "\n" ^ error
                 | None -> "\n(stashed changes were restored)")
            end
          end;
          let outcome =
            try
              Ok
                (let _, current =
                   git w_repo [ "symbolic-ref"; "--short"; "HEAD" ]
                 in
                 if String.trim current <> target then begin
                   let code, output = git w_repo [ "checkout"; target ] in
                   if code <> 0 then
                     fail "swarm: cannot checkout target %S in %s: %s"
                       target w_repo output
                 end;
                 let code, output =
                   run_capture (git_bin ())
                     (git_identity_args w_repo
                     @ [
                         "-C";
                         w_repo;
                         "merge";
                         "--no-ff";
                         "-m";
                         Printf.sprintf "swarm: land %s (%s)" name w_branch;
                         w_branch;
                       ])
                 in
                 if code <> 0 then begin
                   let _, conflicts =
                     git w_repo
                       [ "diff"; "--name-only"; "--diff-filter=U" ]
                   in
                   ignore (git w_repo [ "merge"; "--abort" ]);
                   transact (fun st ->
                       match find_worker st name with
                       | Some w when w.run_id = w_run_id ->
                           w.land_status <- "conflict";
                           touch w;
                           ignore
                             (append_board st ~channel:"swarm"
                                ~kind:"land-conflict"
                                ~text:
                                  (Printf.sprintf
                                     "land %s into %s conflicts: %s" name
                                     target (String.trim conflicts))
                                ~from_:"coordinator" ~to_:"coordinator"
                                ~task_id:"" ~claim_ref:""
                                ~meta:
                                  (Json.Object
                                     [
                                       ("worker", str name);
                                       ("target", str target);
                                       ("taskRunId", num w_run_id);
                                     ]));
                           ((), true)
                       | _ -> ((), false));
                   Json.Object
                     [
                       ("name", str name);
                       ("landed", Json.Bool false);
                       ("landStatus", str "conflict");
                       ("branch", str w_branch);
                       ("target", str target);
                       ( "conflictFiles",
                         Json.Array
                           (String.split_on_char '\n'
                              (String.trim conflicts)
                           |> List.filter (fun s -> s <> "")
                           |> List.map str) );
                       ("error", str output);
                       ( "note",
                         str
                           "merge aborted, main worktree untouched; \
                            worker worktree kept until land -- resolve \
                            on the worker branch, then land again" );
                     ]
                 end
                 else begin
                   let _, sha = git w_repo [ "rev-parse"; "HEAD" ] in
                   let sha = String.trim sha in
                   (* verify before any cleanup: the branch
                      tip really is in the landed history
                      and the worker worktree is clean *)
                   let ancestor_code, _ =
                     git w_repo
                       [ "merge-base"; "--is-ancestor"; w_branch; sha ]
                   in
                   let worktree_clean =
                     if Sys.file_exists w_worktree then
                       not (worktree_dirty w_worktree)
                     else true
                   in
                   let verified = ancestor_code = 0 && worktree_clean in
                   let push_note =
                     if jbool "push" input = Some true then
                       let code, output =
                         git w_repo [ "push"; "origin"; target ]
                       in
                       if code = 0 then "pushed origin/" ^ target
                       else "push failed: " ^ output
                     else ""
                   in
                   let cleanup_warning = ref "" in
                   let retired = ref false in
                   let still_ours = ref false in
                   transact (fun st ->
                       match find_worker st name with
                       | Some w ->
                           if w.run_id = w_run_id then begin
                             still_ours := true;
                             w.land_status <- "landed";
                             w.landed_sha <- sha;
                             w.landed_target <- target;
                             (match commit_sha with
                              | Some c -> w.committed_sha <- c
                              | None -> ());
                             if verified && auto_retire then begin
                               w.state <- "retired";
                               retired := true;
                               if w.finished_at = None then
                                 w.finished_at <- Some (now_ms ());
                               if not (List.mem name st.retired_names)
                               then
                                 st.retired_names <-
                                   st.retired_names @ [ name ]
                             end;
                             touch w
                           end;
                           ignore
                             (append_board st ~channel:"swarm"
                                ~kind:"landed"
                                ~text:
                                  (Printf.sprintf
                                     "landed %s (%s) into %s as %s" name
                                     w_branch target sha)
                                ~from_:"coordinator" ~to_:"coordinator"
                                ~task_id:"" ~claim_ref:""
                                ~meta:
                                  (Json.Object
                                     [
                                       ("worker", str name);
                                       ("target", str target);
                                       ("landedSha", str sha);
                                       ("taskRunId", num w_run_id);
                                     ]));
                           ((), true)
                       | None -> ((), false));
                   (* cleanup only after verification *)
                   let worktree_removed = ref false in
                   let branch_deleted = ref false in
                   (* explicit removeWorktree/deleteBranch are
                      honored even when autoRetire:false keeps
                      the worker record unretired; their
                      defaults follow autoRetire, so nothing
                      is cleaned unless asked. Cleanup also
                      requires the record to still be this run:
                      a redispatch during the merge/push (new
                      run, same worktree/branch) must not have
                      its worktree removed or branch deleted
                      under it. *)
                   (* recheck at cleanup time, not only in the
                      landed transact above: an unretired
                      (autoRetire:false) worker redispatched
                      since then owns this worktree/branch *)
                   if !still_ours then
                     still_ours :=
                       transact (fun st ->
                           ( (match find_worker st name with
                              | Some w ->
                                  w.run_id = w_run_id
                                  && w.land_status = "landed"
                              | None -> false),
                             false ));
                   if
                     verified && !still_ours
                     && (remove_worktree_opt || delete_branch_opt)
                   then begin
                     (* check + remove atomically under the
                        state lock (land_cleanup_remove): the
                        recheck above alone left a window for
                        a redispatch to start in this worktree
                        and then lose it to the removal *)
                     let ours, removed, deleted, warning =
                       land_cleanup_remove ~name ~run_id:w_run_id
                         ~repo:w_repo ~worktree:w_worktree
                         ~branch:w_branch ~remove_worktree_opt
                         ~delete_branch_opt
                     in
                     if not ours then
                       cleanup_warning :=
                         "worker was redispatched during land; \
                          worktree and branch kept for the new run"
                     else begin
                       worktree_removed := removed;
                       branch_deleted := deleted;
                       cleanup_warning := warning
                     end
                   end
                   else if not verified then
                     cleanup_warning :=
                       Printf.sprintf
                         "land verification failed (branch ancestor: \
                          %s, worker worktree clean: %s); worker not \
                          retired, worktree and branch kept"
                         (if ancestor_code = 0 then "yes" else "no")
                         (if worktree_clean then "yes" else "no")
                   else if
                     (not !still_ours)
                     && (remove_worktree_opt || delete_branch_opt)
                   then
                     cleanup_warning :=
                       "worker was redispatched during land; \
                        worktree and branch kept for the new run";
                   Json.Object
                     [
                       ("name", str name);
                       ("landed", Json.Bool true);
                       ("landStatus", str "landed");
                       ("branch", str w_branch);
                       ("target", str target);
                       ("landedSha", str sha);
                       ("verified", Json.Bool verified);
                       ("retired", Json.Bool !retired);
                       ("worktreeRemoved", Json.Bool !worktree_removed);
                       ("branchDeleted", Json.Bool !branch_deleted);
                       ("cleanupWarning", str !cleanup_warning);
                       ("note", str push_note);
                     ]
                 end)
            with exn -> Error exn
          in
          match outcome with
          | Ok result -> restore_stash result
          | Error exn ->
              (* any failure, not just Swarm_error: the dirt
                 in the stash must come back or be named *)
              let restored =
                restore_stash (Json.Object [ ("name", str name) ])
              in
              (match jstr "stashRestoreError" restored with
               | Some error ->
                   raise
                     (Swarm_error
                        ((match exn with
                          | Swarm_error message -> message
                          | other -> Printexc.to_string other)
                        ^ "\n" ^ error))
               | None -> raise exn)
        end)
  end

(* Batch conflict precheck: simulate the merges in order
   with git merge-tree --write-tree (no main worktree
   touched, no refs moved; a dangling commit-tree object
   carries each simulated result into the next merge, so
   worker-vs-worker conflicts are caught too, not just
   worker-vs-target). Worker worktrees are auto-committed
   first, exactly as land would, so uncommitted output is
   part of the simulation. *)
let land_precheck input names =
  let force = jbool "force" input = Some true in
  let sim_refs : (string * string, string) Hashtbl.t = Hashtbl.create 8 in
  (* key by normalized repo path: legacy/differently-spelled
     spellings of one repo must share one simulation chain,
     or worker-vs-worker conflicts across them are missed *)
  let sim_key repo target = (absolutize_path repo, target) in
  let unavailable = ref false in
  let entries =
    List.map
      (fun name ->
        try
          let ( repo,
                worktree,
                branch,
                state,
                _iso,
                run_id,
                land_status,
                landed_sha,
                _landed_target,
                blocking ) =
            land_snapshot name
          in
          (match jstr_any [ "target"; "targetBranch"; "into" ] input with
           | Some target ->
               validate_land_target_name target;
               require_land_target_branch repo target
           | None -> ());
          (* per-target alreadyLanded, as land_one: a landed
             worker named into a target lacking its merge
             simulates a fresh merge (branch kept) or errors
             (branch cleaned up), never prechecks clean *)
          let reland_other_target =
            land_status = "landed"
            &&
            match jstr_any [ "target"; "targetBranch"; "into" ] input with
            | None -> false
            | Some target ->
                not
                  (landed_sha <> ""
                  && fst
                       (git repo
                          [ "merge-base"; "--is-ancestor"; landed_sha; target ])
                     = 0)
          in
          let reland_new_work =
            land_status = "landed"
            && landed_new_work ~repo ~worktree ~branch
                 ~landed_sha
          in
          if
            land_status = "landed" && not reland_other_target
            && not reland_new_work
          then
            ( name,
              Json.Object
                [
                  ("name", str name);
                  ("precheck", str "already-landed");
                  ("branch", str branch);
                ] )
          else if
            reland_other_target
            && not
                 (branch <> ""
                 && fst
                      (git repo
                         [ "rev-parse"; "--verify"; "--quiet"; branch ])
                    = 0)
          then
            ( name,
              Json.Object
                [
                  ("name", str name);
                  ("precheck", str "error");
                  ( "error",
                    str
                      (Printf.sprintf
                         "already landed as %s, but that merge is not                           in the requested target and branch %s no                           longer exists to merge"
                         landed_sha branch) );
                ] )
          else if not (landable_state force state) then
            ( name,
              Json.Object
                [
                  ("name", str name);
                  ("precheck", str "error");
                  ( "error",
                    str
                      (Printf.sprintf "worker is %s, not landable" state)
                  );
                ] )
          else if blocking <> [] then
            ( name,
              Json.Object
                [
                  ("name", str name);
                  ("precheck", str "gate-blocked");
                  ("error", str (gate_block_message name blocking));
                  ( "blockingGates",
                    Json.Array
                      (List.map
                         (fun (gate, status, _note) ->
                           Json.Object
                             [
                               ("gate", str gate);
                               ("status", str status);
                             ])
                         blocking) );
                ] )
          else if branch = "" then
            ( name,
              Json.Object
                [
                  ("name", str name);
                  ("precheck", str "nothing-to-land");
                ] )
          else
            let commit_sha =
              land_commit_worker input name repo worktree branch state
                run_id
            in
            let blocking, tip =
              gate_tip_blocking name repo branch commit_sha
            in
            record_committed_sha name ~run_id tip;
            if blocking <> [] then begin
              ( name,
                Json.Object
                  [
                    ("name", str name);
                    ("precheck", str "gate-blocked");
                    ("error", str (gate_block_message name blocking));
                  ] )
            end
            else begin
            let target = land_target input repo in
            let current =
              match Hashtbl.find_opt sim_refs (sim_key repo target) with
              | Some ref_ -> ref_
              | None -> target
            in
            (* "" = an earlier commit-tree failed and the
               simulation chain for this target is broken:
               simulating against the bare target again would
               miss worker-vs-worker conflicts and report a
               false clean precheck *)
            let code, output =
              if current = "" then (-1, "")
              else
              git repo
                [
                  "merge-tree";
                  "--write-tree";
                  "--name-only";
                  current;
                  branch;
                ]
            in
            if code = 0 then begin
              let tree =
                match String.split_on_char '\n' output with
                | first :: _ -> String.trim first
                | [] -> ""
              in
              let chained =
                if tree = "" then false
                else
                  let code, sim =
                    run_capture (git_bin ())
                      (git_identity_args repo
                      @ [
                          "-C";
                          repo;
                          "commit-tree";
                          tree;
                          "-p";
                          current;
                          "-p";
                          branch;
                          "-m";
                          "swarm land precheck (dangling)";
                        ])
                  in
                  if code = 0 && String.trim sim <> "" then begin
                    Hashtbl.replace sim_refs (sim_key repo target)
                      (String.trim sim);
                    true
                  end
                  else false
              in
              if chained then
                ( name,
                  Json.Object
                    [
                      ("name", str name);
                      ("precheck", str "ok");
                      ("branch", str branch);
                      ("target", str target);
                    ] )
              else begin
                (* this merge simulated clean, but carrying it
                   into the next simulation failed: report
                   unavailable (sequential land, conflict abort
                   protects main) instead of a clean batch
                   precheck, and break the chain for the rest *)
                unavailable := true;
                Hashtbl.replace sim_refs (sim_key repo target) "";
                ( name,
                  Json.Object
                    [
                      ("name", str name);
                      ("precheck", str "unavailable");
                      ("branch", str branch);
                      ("target", str target);
                      ( "note",
                        str
                          "precheck simulation chain broke \
                           (commit-tree failed); landing \
                           sequentially without precheck" );
                    ] )
              end
            end
            else if code = -1 then begin
              unavailable := true;
              ( name,
                Json.Object
                  [
                    ("name", str name);
                    ("precheck", str "unavailable");
                    ("branch", str branch);
                    ("target", str target);
                    ( "note",
                      str
                        "precheck simulation chain broke earlier \
                         (commit-tree failed); landing \
                         sequentially without precheck" );
                  ] )
            end
            else if code = 1 then
              let conflict_files =
                match String.split_on_char '\n' output with
                | _tree :: rest ->
                    let rec take acc = function
                      | [] -> List.rev acc
                      | line :: _ when String.trim line = "" ->
                          List.rev acc
                      | line :: rest -> take (String.trim line :: acc) rest
                    in
                    take [] rest
                | [] -> []
              in
              ( name,
                Json.Object
                  [
                    ("name", str name);
                    ("precheck", str "conflict");
                    ("branch", str branch);
                    ("target", str target);
                    ( "conflictFiles",
                      Json.Array (List.map str conflict_files) );
                  ] )
            else if
              contains output "unknown option"
              || contains output "usage:"
            then begin
              unavailable := true;
              ( name,
                Json.Object
                  [
                    ("name", str name);
                    ("precheck", str "unavailable");
                    ( "note",
                      str
                        "git merge-tree --write-tree unavailable \
                         (git < 2.38); landing sequentially without \
                         precheck" );
                  ] )
            end
            else
              ( name,
                Json.Object
                  [
                    ("name", str name);
                    ("precheck", str "error");
                    ("error", str output);
                  ] )
            end
        with
        | Swarm_error message ->
            ( name,
              Json.Object
                [
                  ("name", str name);
                  ("precheck", str "error");
                  ("error", str message);
                ] )
        | exn ->
            ( name,
              Json.Object
                [
                  ("name", str name);
                  ("precheck", str "error");
                  ("error", str ("swarm: " ^ Printexc.to_string exn));
                ] ))
      names
  in
  let blocked =
    List.exists
      (fun (_, entry) ->
        List.mem (jstr "precheck" entry)
          [ Some "conflict"; Some "error"; Some "gate-blocked" ])
      entries
  in
  (entries, blocked, !unavailable)

let land_action input context =
  (* all:true is session-scoped like pool.list: a new
     coordinator conversation must not land (merge +
     auto-retire) another session's finished workers as
     residue. scope:"all" is the explicit global land;
     no session in context (panel/CLI) keeps the global
     selection. Explicit names always land as named. *)
  let land_scope = ref "all" in
  let skipped_other_session = ref 0 in
  let names =
    match jstr_any [ "name"; "worker" ] input with
    | Some name -> [ name ]
    | None -> (
        match jarr "names" input with
        | Some items -> (
            match
              List.filter_map
                (function Json.String s -> Some s | _ -> None)
                items
            with
            | [] ->
                fail
                  "swarm: land names:[...] needs at least one worker \
                   name (or all:true)"
            | names -> names)
        | None -> (
            match jarr "workers" input with
            | Some items -> (
                match
                  List.filter_map
                    (function Json.String s -> Some s | _ -> None)
                    items
                with
                | [] ->
                    fail
                      "swarm: land workers:[...] needs at least one \
                       worker name (or all:true)"
                | names -> names)
            | None ->
                if jbool "all" input = Some true then begin
                  (* settle host workers first, like pool.list:
                     a finished host worker whose worker-done
                     event was lost still reads running and was
                     silently excluded from land-all *)
                  refresh_host_workers ();
                  let scope_session =
                    match jstr "scope" input with
                    | Some "all" -> None
                    | _ -> (
                        match jstr "sessionID" context with
                        | Some id when id <> "" -> Some id
                        | _ -> None)
                  in
                  land_scope :=
                    (match scope_session with
                     | Some _ -> "session"
                     | None -> "all");
                  let candidates =
                    transact (fun st ->
                        let dirty = refresh_all_local st in
                        ( List.filter_map
                            (fun (w : worker) ->
                              if
                                (* all+force must select the
                                   force-landable states too, not
                                   silently skip error/killed/idle *)
                                landable_state
                                  (jbool "force" input = Some true)
                                  w.state
                                && w.branch <> ""
                              then
                                Some
                                  ( w.name,
                                    (match scope_session with
                                     | Some id ->
                                         w.coordinator_session_id = id
                                     | None -> true),
                                    w.land_status, w.repo,
                                    w.worktree, w.branch,
                                    w.landed_sha )
                              else None)
                            st.workers,
                          dirty ))
                  in
                  (* a landed worker with post-land work is
                     unlanded again (landed_new_work); the git
                     checks run outside the state lock.
                     alreadyLanded is per-target here too: with
                     an explicit target, a worker landed into
                     another branch whose merge the target
                     lacks is unlanded for this land (kept
                     branch re-merges; cleaned-up branch
                     surfaces land_one's explicit error instead
                     of a silent total:0). *)
                  let requested_target =
                    jstr_any [ "target"; "targetBranch"; "into" ] input
                  in
                  let selected, skipped =
                    List.fold_left
                      (fun (selected, skipped)
                           ( name, in_scope, land_status, repo,
                             worktree, branch, landed_sha ) ->
                        if
                          land_status <> "landed"
                          || landed_new_work ~repo ~worktree
                               ~branch ~landed_sha
                          || (match requested_target with
                              | Some target ->
                                  not
                                    (landed_sha <> ""
                                    && fst
                                         (git repo
                                            [
                                              "merge-base";
                                              "--is-ancestor";
                                              landed_sha;
                                              target;
                                            ])
                                       = 0)
                              | None -> false)
                        then
                          if in_scope then
                            (name :: selected, skipped)
                          else (selected, skipped + 1)
                        else (selected, skipped))
                      ([], 0) candidates
                  in
                  skipped_other_session := skipped;
                  List.rev selected
                end
                else
                  fail
                    "swarm: land needs name, names:[...] or all:true \
                     (land every done or retired, unlanded worker)"))
  in
  (* duplicate names land once *)
  let names =
    List.fold_left
      (fun acc name -> if List.mem name acc then acc else acc @ [ name ])
      [] names
  in
  let precheck_enabled =
    land_bool input [ "precheck" ] (List.length names > 1)
  in
  let partial = land_bool input [ "partial"; "landClean" ] false in
  let precheck_entries, precheck_blocked, precheck_unavailable =
    if precheck_enabled && names <> [] then
      land_precheck input names
    else ([], false, false)
  in
  let precheck_of name = List.assoc_opt name precheck_entries in
  let results =
    if precheck_blocked && not partial then
      (* all-or-nothing: a predicted conflict/error stops
         the batch before main is touched *)
      List.map
        (fun name ->
          let entry = Option.value (precheck_of name) ~default:Json.Null in
          Json.Object
            [
              ("name", str name);
              ("landed", Json.Bool false);
              ( "landStatus",
                str
                  (match jstr "precheck" entry with
                   | Some "conflict" -> "precheck-conflict"
                   | Some "gate-blocked" -> "gate-blocked"
                   | Some "error" -> "precheck-error"
                   | _ -> "precheck-ok-not-landed") );
              ("precheck", entry);
            ])
        names
    else
      List.map
        (fun name ->
          let entry = precheck_of name in
          let skip =
            match entry with
            | Some entry ->
                List.mem (jstr "precheck" entry)
                  [ Some "conflict"; Some "error"; Some "gate-blocked" ]
            | None -> false
          in
          if skip then
            Json.Object
              [
                ("name", str name);
                ("landed", Json.Bool false);
                ( "landStatus",
                  str
                    (match entry with
                     | Some e when jstr "precheck" e = Some "conflict" ->
                         "precheck-conflict"
                     | Some e
                       when jstr "precheck" e = Some "gate-blocked" ->
                         "gate-blocked"
                     | _ -> "precheck-error") );
                ("precheck", Option.value entry ~default:Json.Null);
              ]
          else
            try land_one input name
            with
            | Swarm_error message ->
                Json.Object
                  [
                    ("name", str name);
                    ("landed", Json.Bool false);
                    ("landStatus", str "error");
                    ("error", str message);
                  ]
            | exn ->
                (* one worker's git/fs failure must not abort
                   the batch and lose earlier results *)
                Json.Object
                  [
                    ("name", str name);
                    ("landed", Json.Bool false);
                    ("landStatus", str "error");
                    ("error", str ("swarm: " ^ Printexc.to_string exn));
                  ])
        names
  in
  (* land auto-retire frees pool slots: promote queued
     pool-full dispatches now *)
  (try promote_queued () with _ -> ());
  let landed =
    List.length
      (List.filter
         (fun r ->
           Json.find "landed" r = Some (Json.Bool true)
           && Json.find "alreadyLanded" r <> Some (Json.Bool true))
         results)
  in
  Json.Object
    ([
       ("ok", Json.Bool true);
       ("landed", num landed);
       ("total", num (List.length results));
       ("scope", str !land_scope);
       ("skippedOtherSession", num !skipped_other_session);
       ("results", Json.Array results);
     ]
    @
    if precheck_entries = [] then []
    else
      [
        ( "precheck",
          Json.Array (List.map snd precheck_entries) );
        ("precheckBlocked", Json.Bool precheck_blocked);
        ( "note",
          str
            (if precheck_blocked && not partial then
               "batch precheck found conflicts/errors; nothing was \
                landed (pass partial:true to land the clean workers, \
                or precheck:false to land sequentially)"
             else if precheck_blocked then
               "partial land: precheck-conflicting workers were skipped"
             else if precheck_unavailable then
               "batch precheck unavailable for some workers \
                (see per-worker precheck notes); landed \
                sequentially without precheck for them"
             else "batch precheck clean") );
      ])

(* Host wakeup timer registration. A schedule is not just a
   local board entry waiting for the next tool call: creating
   one registers wakeup.schedule with the host, whose timer
   fires a TUI toast plus an on_event wakeup back to this
   plugin (which appends the board entry and promotes the
   queue). The local scheduler tick remains the fallback and
   the board truth when the host has no wakeup handler;
   on_host_event dedupes tick-vs-host firing via the
   schedule's fired flag so exactly one board entry lands.
   Call only where the host services reverse RPCs: tool
   calls and plugin load. Result is surfaced to the caller,
   never silent. *)
let host_wakeup_schedule (sched : schedule) =
  if env "OPENCODE_SWARM_WAKEUP_HOST" = Some "0" then
    Error "host wakeup disabled by OPENCODE_SWARM_WAKEUP_HOST=0"
  else
    try
      Plugin_sdk.call_host "wakeup.schedule"
        (Json.Object
           [
             ("id", str sched.id);
             ("atEpochMs", num sched.at_ms);
             ( "event",
               Json.Object
                 [
                   ( "text",
                     str
                       (if sched.event <> "" then sched.event
                        else "scheduled wakeup " ^ sched.id) );
                   ("channel", str sched.channel);
                   ("scheduleId", str sched.id);
                 ] );
           ])
    with exn -> Error (Printexc.to_string exn)

let host_wakeup_cancel id =
  if env "OPENCODE_SWARM_WAKEUP_HOST" = Some "0" then
    Error "host wakeup disabled by OPENCODE_SWARM_WAKEUP_HOST=0"
  else
    try
      Plugin_sdk.call_host "wakeup.cancel"
        (Json.Object [ ("id", str id) ])
    with exn -> Error (Printexc.to_string exn)

let host_wakeup_json = function
  | Ok result -> result
  | Error message -> Json.Object [ ("error", str message) ]

(* Fire due schedules into the board (kind "wakeup") and
   reap finished workers, posting worker-done/error board
   entries: the coordinator wakeup surface. Runs on the
   scheduler thread and at the head of every tool call, so
   wakeups land even without the thread. Never calls the
   host (stdin belongs to the main loop); the host timer
   registered at schedule creation is the event-driven
   path, this tick is the fallback/board truth. *)
let tick () =
  let finished_done = ref [] in
  (* tick never calls the host: it runs at the head of
     every tool call and on the scheduler thread, and a
     session.status RPC per running worker here made
     board/list calls queue behind host round-trips *)
  let saved = host_calls_allowed () in
  set_host_calls_allowed false;
  Fun.protect
    ~finally:(fun () -> set_host_calls_allowed saved)
    (fun () ->
  ignore
    (with_state (fun st ->
         let now = now_ms () in
         let dirty = ref false in
         List.iter
           (fun (sched : schedule) ->
             if (not sched.fired) && sched.at_ms <= now then begin
               sched.fired <- true;
               dirty := true;
               ignore
                 (append_board st ~channel:sched.channel ~kind:"wakeup"
                    ~text:
                      (if sched.event <> "" then sched.event
                       else "scheduled wakeup " ^ sched.id)
                    ~from_:"swarm" ~to_:"coordinator" ~task_id:""
                    ~claim_ref:""
                    ~meta:
                      (Json.Object
                         [
                           ("scheduleId", str sched.id);
                           ("atEpochMs", num sched.at_ms);
                         ]))
             end)
           st.schedules;
         List.iter
           (fun (w : worker) ->
             let before = w.state in
             (* board evidence settles without a duplicate
                board post (the entry is already there) *)
             let from_board = settle_from_board st w in
             if from_board then begin
               dirty := true;
               if before = "running" && w.state = "done" then
                 finished_done := w.name :: !finished_done
             end;
             if (not from_board) && refresh_worker w then begin
               dirty := true;
               if before = "running" && w.state = "done" then
                 finished_done := w.name :: !finished_done;
               if
                 before = "running"
                 && (w.state = "done" || w.state = "error")
               then
                 ignore
                   (append_board st ~channel:"swarm"
                      ~kind:
                        (if w.state = "done" then "worker-done"
                         else "worker-error")
                      ~text:
                        (Printf.sprintf "worker %s %s (exit %s)" w.name
                           w.state
                           (match w.exit_code with
                            | Some code -> string_of_int code
                            | None -> "unknown"))
                      ~from_:w.name ~to_:"coordinator" ~task_id:""
                      ~claim_ref:""
                      ~meta:
                        (Json.Object
                           [
                             ("worker", str w.name);
                             ("taskRunId", num w.run_id);
                             ("state", str w.state);
                             ("exitCode", opt_num w.exit_code);
                           ]))
             end)
           st.workers;
         (* also catch workers settled by a pool.list /
            wait refresh, not only tick transitions *)
         List.iter
           (fun (w : worker) ->
             if
               w.state = "done" && w.branch <> "" && w.committed_sha = ""
               && w.land_status <> "landed"
               && w.land_status <> "commit-error"
               && not (List.mem w.name !finished_done)
             then finished_done := w.name :: !finished_done)
           st.workers;
         ((), !dirty))));
  (* auto-commit finished worktree workers outside the
     state lock; on the scheduler thread this is free, at
     a tool-call head it is one small git commit *)
  List.iter auto_commit_worker !finished_done;
  (* Empty-delivery auto-retry: done with no final text
     is not a delivery; re-ask the same worker (same
     worktree/session affinity) for its final report,
     cap 2, then leave it error/empty for the coordinator
     (switch model / re-dispatch). *)
  let empty_retry =
    transact (fun st ->
        let names =
          List.filter_map
            (fun (w : worker) ->
              if
                w.state = "error" && w.land_status = "empty-delivery"
                && w.delivery_status = "empty" && w.empty_retries <= 2
                && String.trim w.task <> "" && w.worktree <> ""
              then begin
                w.delivery_status <- "retrying";
                Some (w.name, w.task)
              end
              else None)
            st.workers
        in
        (names, names <> []))
  in
  List.iter
    (fun (name, task) ->
      try
        ignore
          (start_run name (Json.Object [])
             (task
             ^ "\n\n[swarm empty-delivery retry] Your previous run                 completed with no final text, which does not count                 as a delivery. Continue in this same worktree and                 finish with a concrete final report: what changed,                 per-file done/partial/not-started for your scoped                 files, commit SHA if any, and remaining gaps."))
      with _ ->
        ignore
          (with_state (fun st ->
               (match find_worker st name with
                | Some w when w.delivery_status = "retrying" ->
                    w.delivery_status <- "empty"
                | _ -> ());
               ((), true))))
    empty_retry

let scheduler_started = ref false

(* Called from on_load, inside the load request where the
   host services reverse RPCs: subscribe to the board,
   re-register persisted unfired schedules with the host
   timer (host timers do not survive a host/plugin restart;
   past-due ones fire immediately and dedupe against tick),
   and promote any queued dispatch a restart left behind a
   free slot. All best-effort: the local tick/board remain
   the fallback when the host lacks the handlers. *)
let start_scheduler () =
  if not !scheduler_started then begin
    scheduler_started := true;
    ensure_board_subscription ();
    (try
       let pending =
         transact (fun st ->
             (List.filter (fun (s : schedule) -> not s.fired) st.schedules, false))
       in
       List.iter (fun sched -> ignore (host_wakeup_schedule sched)) pending
     with _ -> ());
    (try promote_queued () with _ -> ());
    ignore
      (Thread.create
         (fun () ->
           while true do
             (try tick () with _ -> ());
             (* Advance the queue whenever a slot is free,
                not only on the coordinator's next tool call:
                inline in subprocess mode (spawn needs no
                host), via the detached promotion thread in
                host-session mode (its session.spawn frame is
                serviced at the next host request). Completion
                events promote synchronously in on_host_event;
                this covers pid-fallback workers settling in
                tick, which produce no host event. *)
             (try
                let advance =
                  transact (fun st ->
                      ( List.exists
                          (fun (w : worker) ->
                            w.state = "queued"
                            && if is_pending_pool w then
                                 active_count st < pool_cap st
                                 && ((String.trim w.task = ""
                                      && prompt_text w.queued_input = None)
                                     || jbool "spawn" w.queued_input
                                        = Some false
                                     || slot_free st)
                               else w.worktree <> "" && slot_free st)
                          st.workers,
                        false ))
                in
                if advance then
                  if host_session_enabled () then promote_queued_async ()
                  else promote_queued ()
              with _ -> ());
             Unix.sleepf 0.5
           done)
         ())
  end

let schedule_action input =
  let at_ms =
    match jint "atEpochMs" input with
    | Some value -> Some value
    | None -> (
        match
          jint "delayMs" input
          |> Option.fold ~none:(jint "afterMs" input) ~some:(fun v -> Some v)
        with
        | Some delay -> Some (now_ms () + delay)
        | None -> None)
  in
  match at_ms with
  | None ->
      (* bare schedule with no time = list *)
      let schedules =
        transact (fun st -> (List.map schedule_to_json st.schedules, false))
      in
      Json.Object
        [ ("ok", Json.Bool true); ("schedules", Json.Array schedules) ]
  | Some at_ms ->
      let sched =
        transact (fun st ->
            let id =
              match jstr "id" input with
              | Some id -> id
              | None ->
                  let id = Printf.sprintf "sched-%d" st.next_schedule in
                  st.next_schedule <- st.next_schedule + 1;
                  id
            in
            (* same id replaces, per the wakeup hook design *)
            st.schedules <-
              List.filter (fun (s : schedule) -> s.id <> id) st.schedules;
            let sched =
              {
                id;
                at_ms;
                event =
                  Option.value
                    (jstr_any [ "event"; "text"; "message" ] input)
                    ~default:"";
                channel =
                  Option.value (jstr "channel" input) ~default:"swarm";
                fired = false;
                schedule_created_at = now_ms ();
                schedule_extras = [];
              }
            in
            st.schedules <- st.schedules @ [ sched ];
            (sched, true))
      in
      (* Register the host timer now (same id replaces host
         side too); the local tick stays as fallback. Host
         absence is explicit in the result, not silent. *)
      let host = host_wakeup_schedule sched in
      Json.Object
        [
          ("ok", Json.Bool true);
          ("schedule", schedule_to_json sched);
          ("hostWakeup", host_wakeup_json host);
        ]

let schedule_cancel input =
  let id =
    match jstr "id" input with
    | Some id -> id
    | None -> fail "swarm: schedule cancel needs id"
  in
  let removed =
    transact (fun st ->
        let before = List.length st.schedules in
        st.schedules <-
          List.filter (fun (s : schedule) -> s.id <> id) st.schedules;
        (List.length st.schedules < before, true))
  in
  (* Cancel the host timer too (idempotent host side), even
     when the local record was already gone. *)
  let host = host_wakeup_cancel id in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("id", str id);
      ("removed", Json.Bool removed);
      ("hostWakeup", host_wakeup_json host);
    ]

(* ---------- config / quota ---------- *)

let config_json st =
  Json.Object
    [
      ("config", config_to_json st.config);
      ("allocationRules", allocation_rules_json);
      ("statePath", str (state_path ()));
      ("activeWorkers", num (active_count st));
      ("runningWorkers", num (running_count st));
      ("queuedWorkers", num (queued_count st));
      ("threads", num st.config.threads);
      ("retiredNames", Json.Array (List.map str st.retired_names));
      ("locale", str (i18n_locale ()));
    ]

let config_get () =
  transact (fun st -> (config_json st, false))
  |> fun json ->
  match json with
  | Json.Object fields -> Json.Object (("ok", Json.Bool true) :: fields)
  | other -> other

let config_set input =
  let result =
    transact (fun st ->
        let cfg = st.config in
        let models =
          Option.value (jobj "models" input) ~default:(Json.Object [])
        in
        let tiers =
          Option.value (jobj "tiers" input) ~default:(Json.Object [])
        in
        let set_model field sources =
          List.find_map (fun source -> jstr_present field source) sources
        in
        (match jint "maxWorkers" input with
         | Some value ->
             if value < 1 || value > 256 then
               fail "swarm: maxWorkers must be between 1 and 256 (got %d)"
                 value;
             cfg.max_workers <- value
         | None -> ());
        (match
           set_model "coordinator" [ models ]
           |> Option.fold
                ~none:(jstr_present "coordinatorModel" input)
                ~some:(fun v -> Some v)
         with
         | Some value -> cfg.coordinator_model <- value
         | None -> ());
        (match
           set_model "worker" [ models ]
           |> Option.fold ~none:(jstr_present "workerModel" input) ~some:(fun v -> Some v)
         with
         | Some value -> cfg.worker_model <- value
         | None -> ());
        (match
           set_model "reviewer" [ models ]
           |> Option.fold
                ~none:(jstr_present "reviewerModel" input)
                ~some:(fun v -> Some v)
         with
         | Some value -> cfg.reviewer_model <- value
         | None -> ());
        (match set_model "cheap" [ tiers ] with
         | Some value -> cfg.tier_cheap <- value
         | None -> ());
        (match set_model "standard" [ tiers ] with
         | Some value -> cfg.tier_standard <- value
         | None -> ());
        (match set_model "strong" [ tiers ] with
         | Some value -> cfg.tier_strong <- value
         | None -> ());
        (match jint "threads" input with
         | Some value ->
             if value < 0 || value > 64 then
               fail
                 "swarm: threads must be between 0 and 64 (0 = \
                  unlimited, got %d)"
                 value;
             cfg.threads <- value;
             (* pool cap must not block requested concurrency:
                /swarm-threads 32 works even though maxWorkers
                defaults to 12 *)
             if value > cfg.max_workers then cfg.max_workers <- value
         | None -> ());
        (match jint "wakeupIntervalMs" input with
         | Some value -> cfg.wakeup_interval_ms <- value
         | None -> ());
        let gates =
          Option.value (jobj "gates" input) ~default:(Json.Object [])
        in
        let set_gate field apply =
          match
            match jbool field gates with
            | Some _ as v -> v
            | None -> jbool field input
          with
          | Some value -> apply value
          | None -> ()
        in
        set_gate "requireReview" (fun v -> cfg.require_review <- v);
        set_gate "requireTest" (fun v -> cfg.require_test <- v);
        set_gate "requireAcceptance" (fun v ->
            cfg.require_acceptance <- v);
        (match
           match jint "maxRounds" gates with
           | Some _ as v -> v
           | None -> jint "gateMaxRounds" input
         with
         | Some value ->
             if value < 0 || value > 100 then
               fail "swarm: gates.maxRounds must be 0..100 (0 = unlimited)";
             cfg.gate_max_rounds <- value
         | None -> ());
        (match jint "fixedPoolSize" input with
         | Some value ->
             if value < 0 || value > 64 then
               fail "swarm: fixedPoolSize must be 0..64";
             cfg.fixed_pool_size <- value
         | None -> ());
        (match jint "taskFileLimit" input with
         | Some value ->
             if value < 0 || value > 1000 then
               fail "swarm: taskFileLimit must be 0..1000 (0=unlimited)";
             cfg.task_file_limit <- value
         | None -> ());
        (match jbool "requireAudit" input with
         | Some value -> cfg.require_audit <- value
         | None -> ());
        (config_json st, true))
  in
  match result with
  | Json.Object fields -> Json.Object (("ok", Json.Bool true) :: fields)
  | other -> other

(* Quota: ask the host (generic quota.query reverse RPC,
   docs/SWARM-HOOKS.md). Unknown is explicit, never
   invented numbers and never relabelled "ok"; allocation
   judges the target model's provider from the recorded
   per-provider entries (quota_status_for_model) and
   treats unknown/exhausted as "use the role default".
   The headline quotaStatus here is that provider's
   status when one was requested, else a worst-of summary
   for display only. OPENCODE_SWARM_QUOTA_HOST=0 skips
   the host call (offline tests). *)
let quota_action input =
  let provider = jstr "providerID" input in
  let host_result =
    if env "OPENCODE_SWARM_QUOTA_HOST" = Some "0" then
      Error "host quota query disabled by OPENCODE_SWARM_QUOTA_HOST=0"
    else
      try
        Plugin_sdk.call_host "quota.query"
          (Json.Object
             (match provider with
              | Some provider -> [ ("providerID", str provider) ]
              | None -> []))
      with exn -> Error (Printexc.to_string exn)
  in
  let providers, source, host_error =
    match host_result with
    | Ok (Json.Array items) ->
        ( items,
          "host",
          if items = [] then "host returned no providers" else "" )
    | Ok (Json.Object _ as json) -> (
        match jarr "providers" json with
        | Some items ->
            ( items,
              "host",
              if items = [] then "host returned no providers" else "" )
        | None -> ([], "unknown", "host returned no providers"))
    | Ok _ -> ([], "unknown", "host returned unexpected shape")
    | Error message -> ([], "unknown", message)
  in
  let providers = List.map annotate_quota_entry providers in
  let quota_status =
    match provider with
    | Some provider -> quota_status_for_provider providers provider
    | None -> quota_status_of_providers providers
  in
  let summary =
    transact (fun st ->
        let _ = refresh_all_local st in
        let record =
          Json.Object
            [
              ("source", str source);
              ("providerID", opt_str provider);
              ("quotaStatus", str quota_status);
              ("providers", Json.Array providers);
              ("hostError", str host_error);
              ("checkedAt", num (now_ms ()));
            ]
        in
        st.last_quota <- Some record;
        st.quota_checked_at <- Some (now_ms ());
        ( Json.Object
            [
              ("ok", Json.Bool true);
              ("source", str source);
              ("providerID", opt_str provider);
              ("quotaStatus", str quota_status);
              ("providers", Json.Array providers);
              ("hostError", str host_error);
              ( "pool",
                Json.Object
                  [
                    ("activeWorkers", num (active_count st));
                    ( "runningWorkers",
                      num
                        (List.length
                           (List.filter
                              (fun (w : worker) -> w.state = "running")
                              st.workers)) );
                    ("maxWorkers", num st.config.max_workers);
                  ] );
              ("models", config_to_json st.config);
              ("allocationRules", allocation_rules_json);
            ],
          true ))
  in
  summary

(* ---------- workflow ---------- *)

let prompt_of input =
  match prompt_text input with
  | Some prompt -> prompt
  | None -> fail "swarm: this action needs a prompt/task"

(* Ensure a worker for a workflow task: existing idle
   member by name, else create (worktree + allocation). *)
(* Returns (name, pending_at_creation). A live member is
   reused; a retired name creates a new auto-incremented
   worker (foo-2) instead of erroring or resurrecting the
   burned name. A freshly created worker may be a
   pending-pool placeholder (pool full): its task is
   already stored, the caller must not start_run it --
   promotion owns the start, even if it already happened
   by the time the caller looks. *)
let ensure_worker input context =
  (* Fixed-pool module affinity: a dispatch naming a
     module but no worker reuses that module's fixed
     worker (same session/worktree/branch) instead of
     creating a fresh worker every round. *)
  let input =
    match (jstr "name" input, jstr_any [ "module"; "affinity" ] input) with
    | None, Some module_name -> (
        let fixed_name =
          transact (fun st ->
              ( (match
                   List.find_opt
                     (fun (w : worker) ->
                       w.module_name = module_name
                       && w.state <> "retired")
                     st.workers
                 with
                 | Some w -> Some w.name
                 | None -> None),
                false ))
        in
        match (fixed_name, input) with
        | Some name, Json.Object fields ->
            Json.Object (("name", str name) :: fields)
        | _ -> input)
    | _ -> input
  in
  match jstr "name" input with
  | Some name ->
      let existing =
        transact (fun st ->
            let dirty = refresh_all_local st in
            ( (match find_worker st name with
               | Some w when w.state <> "retired" ->
                   Some
                     ( w.repo,
                       w.worktree,
                       w.branch,
                       w.base_ref,
                       is_pending_pool w
                       && String.trim w.task = ""
                       && prompt_text w.queued_input = None,
                       w.queued_input )
               | _ -> None),
              dirty ))
      in
      (match existing with
       | None -> create_worker input context
       | Some (repo, worktree, branch, base_ref, pending_idle, queued_input) ->
           (* Reuse is by name, but an explicit repo/worktree/
              branch/isolation in this dispatch that names a
              different workspace must not silently run in the
              old worker's worktree and land into its repo.
              The context directory is not explicit: dispatch
              by name from another cwd still reuses. *)
           let nonblank field =
             match jstr field input with
             | Some value when String.trim value <> "" -> Some value
             | _ -> None
           in
           let mismatch what asked actual =
             fail
               "swarm: worker %S already exists with %s %S, but this \
                dispatch asks for %S; retire it or dispatch a new \
                name instead of silently reusing the old workspace"
               name what actual asked
           in
           (match
              List.find_map nonblank
                [ "repo"; "directory"; "workspace"; "cwd" ]
            with
            | Some dir when repo <> "" ->
                (* a worktree worker's repo is the git toplevel
                   (asking from any subdir of it reuses); a
                   shared worker's repo is the directory itself
                   it runs in, so asking for that same subdir
                   must compare directly -- toplevel-folding it
                   refused reuse of the exact directory, and
                   asking for a sibling subdir of one repo
                   would have passed while running elsewhere *)
                let asked =
                  if branch = "" then absolutize_path dir
                  else
                    match git_toplevel (absolutize_path dir) with
                    | Ok top -> absolutize_path (String.trim top)
                    | Error _ -> absolutize_path dir
                in
                if asked <> absolutize_path repo then
                  mismatch "repo" asked repo
            | _ -> ());
           (* finish_creation also accepts the worktree path
              as a string in [worktree] itself: that spelling
              must mismatch-check too, not silently reuse *)
           let asked_worktree =
             match
               List.find_map nonblank [ "worktreePath"; "worktreeDir" ]
             with
             | Some _ as path -> path
             | None -> nonblank "worktree"
           in
           (match asked_worktree with
            | Some path when worktree <> "" ->
                if absolutize_path path <> absolutize_path worktree then
                  mismatch "worktree" (absolutize_path path) worktree
            | Some path when repo <> "" ->
                mismatch "worktree" (absolutize_path path) "(shared)"
            | _ -> ());
           (match nonblank "branch" with
            | Some asked when branch <> "" && asked <> branch ->
                mismatch "branch" asked branch
            | Some asked when branch = "" && repo <> "" ->
                mismatch "branch" asked "(shared)"
            | _ -> ());
           (match
              List.find_map nonblank [ "baseRef"; "base" ]
            with
            | Some asked
              when branch <> "" && base_ref <> ""
                   && String.trim asked <> String.trim base_ref ->
                mismatch "baseRef" asked base_ref
            | Some asked when branch = "" && repo <> "" ->
                mismatch "baseRef" asked "(shared)"
            | _ -> ());
           let want_shared =
             jbool "worktree" input = Some false
             || jstr "isolation" input = Some "none"
           in
           let want_worktree =
             jbool "worktree" input = Some true
             || jstr "isolation" input = Some "worktree"
           in
           if want_shared && branch <> "" then
             mismatch "isolation" "shared" ("worktree branch " ^ branch);
           if want_worktree && branch = "" && repo <> "" then
             mismatch "isolation" "worktree" "shared";
           (* A pending-pool placeholder created idle (pool
              full, spawn:false / no prompt) has no queued
              task to conflict with: dispatching its name
              must fill the stored dispatch, not fail
              queued_conflict over an empty task and strand
              the name until promotion. Explicit workspace
              fields compare against the stored creation
              input (w.repo/worktree are still empty). *)
           match (pending_idle, prompt_text input) with
           | true, Some prompt ->
               (match
                  List.find_map nonblank
                    [ "repo"; "directory"; "workspace"; "cwd" ]
                with
                | Some dir -> (
                    match
                      List.find_map
                        (fun field -> jstr field queued_input)
                        [ "repo"; "directory"; "workspace"; "cwd" ]
                    with
                    | Some stored ->
                        (* stored shared dispatch runs in the
                           stored directory itself: compare it
                           directly, not toplevel-folded (same
                           rule as an existing shared worker) *)
                        let stored_shared =
                          jbool "worktree" queued_input = Some false
                          || jstr "isolation" queued_input
                             = Some "none"
                        in
                        let canon d =
                          if stored_shared then absolutize_path d
                          else
                            match git_toplevel (absolutize_path d) with
                            | Ok top -> absolutize_path (String.trim top)
                            | Error _ -> absolutize_path d
                        in
                        if canon dir <> canon stored then
                          mismatch "repo" (canon dir) stored
                    | _ -> ())
                | None -> ());
               (* branch/worktree/isolation likewise compare
                  against the stored creation input (with
                  finish_creation's defaults): the generic
                  checks above see empty repo/worktree/branch
                  on a placeholder and skip, so an explicit
                  different branch/path was silently dropped
                  and promotion created the stored one *)
               let stored_nonblank field =
                 match jstr field queued_input with
                 | Some value when String.trim value <> "" -> Some value
                 | _ -> None
               in
               (match nonblank "branch" with
                | Some asked ->
                    let stored =
                      Option.value (stored_nonblank "branch")
                        ~default:("swarm/" ^ name)
                    in
                    if asked <> stored then
                      mismatch "branch" asked stored
                | None -> ());
               (* baseRef likewise: promotion creates the
                  worktree from the stored base, so a fill
                  dispatch naming another base was silently
                  dropped and the worker branched off the
                  stored ref instead *)
               (match
                  List.find_map nonblank [ "baseRef"; "base" ]
                with
                | Some asked ->
                    let stored =
                      Option.value
                        (List.find_map stored_nonblank
                           [ "baseRef"; "base" ])
                        ~default:"HEAD"
                    in
                    if String.trim asked <> String.trim stored then
                      mismatch "baseRef" asked stored
                | None -> ());
               (match asked_worktree with
                | Some path -> (
                    let stored =
                      match
                        List.find_map stored_nonblank
                          [ "worktreePath"; "worktreeDir"; "worktree" ]
                      with
                      | Some stored -> Some (absolutize_path stored)
                      | None -> (
                          (* finish_creation's default path *)
                          match
                            List.find_map stored_nonblank
                              [ "repo"; "directory"; "workspace"; "cwd" ]
                          with
                          | Some dir -> (
                              match
                                git_toplevel (absolutize_path dir)
                              with
                              | Ok top ->
                                  let repo =
                                    absolutize_path (String.trim top)
                                  in
                                  Some
                                    (Filename.concat
                                       (Filename.concat
                                          (Filename.dirname repo)
                                          (Filename.basename repo
                                           ^ "-swarm"))
                                       name)
                              | Error _ -> None)
                          | None -> None)
                    in
                    match stored with
                    | Some stored
                      when absolutize_path path = stored ->
                        ()
                    | Some stored ->
                        mismatch "worktree" (absolutize_path path)
                          stored
                    | None ->
                        mismatch "worktree" (absolutize_path path)
                          "(stored default)")
                | None -> ());
               let stored_shared =
                 jbool "worktree" queued_input = Some false
                 || jstr "isolation" queued_input = Some "none"
               in
               if want_shared && not stored_shared then
                 mismatch "isolation" "shared" "worktree";
               if want_worktree && stored_shared then
                 mismatch "isolation" "worktree" "shared";
               transact (fun st ->
                   match find_worker st name with
                   | Some w
                     when is_pending_pool w
                          && String.trim w.task = ""
                          && prompt_text w.queued_input = None ->
                       apply_run_input st w input prompt;
                       w.task <- prompt;
                       (match jstr "sessionID" context with
                        | Some id when id <> "" ->
                            w.coordinator_session_id <- id;
                            w.queued_parent_session_id <- id
                        | _ -> ());
                       w.queued_input <-
                         (match w.queued_input with
                          | Json.Object fields ->
                              Json.Object
                                (( "prompt", str prompt)
                                 :: ("spawn", Json.Bool true)
                                 :: List.filter
                                      (fun (key, _) ->
                                        not
                                          (List.mem key
                                             [
                                               "prompt";
                                               "task";
                                               "text";
                                               "message";
                                               "spawn";
                                               "sessionID";
                                             ]))
                                      fields
                                @
                                match jstr "sessionID" context with
                                | Some id -> [ ("sessionID", str id) ]
                                | None -> [])
                          | _ ->
                              Json.Object
                                [
                                  ("name", str name);
                                  ("prompt", str prompt);
                                  ("spawn", Json.Bool true);
                                ]);
                       touch w;
                       ((name, true), true)
                   | Some w when w.state = "idle" ->
                       (* promoted between the check and here:
                          caller starts it normally *)
                       ((name, false), false)
                   | Some w -> queued_conflict w
                   | None -> fail "swarm: no worker named %S" name)
           | _ -> (name, false))
  | None -> create_worker input context

(* A synchronous join inside one tool call blocks the
   single plugin host lock for the whole wave: the host
   tool timeout (30s) kills the call, and every board.post
   / pool.list / board.list queued behind it times out too
   (real-use failure). So workflow actions spawn and
   return by default; the coordinator is woken by
   worker-done. await:true joins, but the wait is capped
   below the host tool timeout and returns running
   workers instead of dying. *)
let join_cap_ms = 20_000

let join_timeout_ms input =
  match jint "timeoutMs" input with
  | Some ms when ms > 0 -> min ms join_cap_ms
  | _ -> join_cap_ms

let want_await input =
  jbool "await" input = Some true || jbool "background" input = Some false

let agent_action input context =
  let prompt = prompt_of input in
  let name, pending = ensure_worker input context in
  let pid =
    if pending then 0
    else
      start_run ?parent_session_id:(jstr "sessionID" context) name input
        prompt
  in
  if not (want_await input) then
    Json.Object
      [
        ("ok", Json.Bool true);
        ("worker", worker_snapshot name);
        ("pid", num pid);
        ("background", Json.Bool true);
        ( "note",
          str
            "worker running in background; coordinator is woken on \
             worker-done, or poll pool.list / board.list" );
      ]
  else
    let snapshot, timed_out =
      wait_worker name
        ~timeout_ms:(Some (join_timeout_ms input))
        ~kill_on_timeout:
          (Option.value (jbool "killOnTimeout" input) ~default:false)
    in
    if not timed_out then auto_commit_worker name;
    Json.Object
      [
        ("ok", Json.Bool true);
        ("worker", (if timed_out then snapshot else worker_snapshot name));
        ("pid", num pid);
        ("timedOut", Json.Bool timed_out);
      ]

let merge_input defaults item =
  match (defaults, item) with
  | Json.Object default_fields, Json.Object item_fields ->
      let item_keys = List.map fst item_fields in
      Json.Object
        (item_fields
        @ List.filter
            (fun (key, _) -> not (List.mem key item_keys))
            default_fields)
  | _, item -> item

(* Wave: spawn every task first, then join on terminal
   states. A spawn failure is recorded per task and does
   not abort the wave. *)
let parallel_action input context =
  let tasks =
    match jarr "tasks" input with
    | Some tasks -> tasks
    | None -> (
        match jarr "prompts" input with
        | Some prompts ->
            List.map
              (fun prompt ->
                match prompt with
                | Json.String text ->
                    Json.Object [ ("prompt", Json.String text) ]
                | other -> other)
              prompts
        | None -> (
            match jarr "workers" input with
            | Some names ->
                let prompt = prompt_of input in
                List.map
                  (fun name ->
                    Json.Object
                      [ ("name", name); ("prompt", Json.String prompt) ])
                  names
            | None ->
                fail
                  "swarm: parallel needs tasks:[{name?,prompt,...}], \
                   prompts:[...] or workers:[names] with a prompt"))
  in
  if tasks = [] then fail "swarm: parallel needs at least one task";
  let defaults =
    Json.Object
      (List.filter
         (fun (key, value) ->
           (* worktree as a string is a path, like
              worktreePath: sharing it across the wave made
              every task fight over one worktree directory.
              Only the boolean spelling is a wave default. *)
           (key <> "worktree"
           || match value with Json.Bool _ -> true | _ -> false)
           && List.mem key
             [
               (* every wave-level field a task may omit,
                  aliases included: omitting cwd/quotaState/
                  base/isolation/queue here silently ran the
                  wave in the context directory, with the
                  stored quota, off HEAD, worktree-isolated
                  and queued, whatever the wave asked for.
                  branch/worktreePath stay per-task: one
                  shared value would collide across tasks. *)
               "repo";
               "directory";
               "workspace";
               "cwd";
               "model";
               "tier";
               "role";
               "kind";
               "taskKind";
               "quota";
               "quotaState";
               "agent";
               "worktree";
               "isolation";
               "queue";
               "baseRef";
               "base";
             ])
         (match input with Json.Object fields -> fields | _ -> []))
  in
  (* wave-start lands BEFORE spawning: if anything dies
     mid-wave, the board shows the intended wave and the
     missing worker can be re-dispatched by name *)
  ignore
    (with_state (fun st ->
         ignore
           (append_board st ~channel:"swarm" ~kind:"wave-start"
              ~text:
                (Printf.sprintf "parallel wave: %d task(s) [%s]"
                   (List.length tasks)
                   (String.concat ", "
                      (List.map
                         (fun item ->
                           Option.value (jstr "name" item)
                             ~default:"(unnamed)")
                         tasks)))
              ~from_:"coordinator" ~to_:"" ~task_id:"" ~claim_ref:""
              ~meta:Json.Null);
         ((), true)));
  (* Spawn phase: every task isolated -- one failure
     (non-git explicit worktree, name clash, host error)
     is recorded per task and never stops the rest of the
     wave. spawnMs per task makes a slow spawn visible
     instead of a silent missing worker. *)
  let started =
    List.map
      (fun item ->
        let item = merge_input defaults item in
        let t0 = Unix.gettimeofday () in
        let spawn_ms () =
          int_of_float ((Unix.gettimeofday () -. t0) *. 1000.0)
        in
        try
          let prompt = prompt_of item in
          let name, pending = ensure_worker item context in
          let pid =
            if pending then 0
            else
              start_run ?parent_session_id:(jstr "sessionID" context) name
                item prompt
          in
          (name, Ok pid, spawn_ms ())
        with Swarm_error message ->
          ( Option.value (jstr "name" item) ~default:"(unnamed)",
            Error message,
            spawn_ms () ))
      tasks
  in
  let await = want_await input in
  let kill_on_timeout =
    Option.value (jbool "killOnTimeout" input) ~default:false
  in
  let deadline =
    if await then
      Some
        (Unix.gettimeofday ()
        +. (float_of_int (join_timeout_ms input) /. 1000.0))
    else None
  in
  let results =
    List.map
      (fun (name, outcome, spawn_ms) ->
        match outcome with
        | Error message ->
            Json.Object
              [
                ("name", str name);
                ("state", str "error");
                ("error", str message);
                ("spawnMs", num spawn_ms);
              ]
        | Ok pid ->
            if not await then
              match worker_snapshot name with
              | Json.Object fields ->
                  Json.Object
                    (fields
                    @ [ ("pid", num pid); ("spawnMs", num spawn_ms) ])
              | other -> other
            else
              let remaining =
                match deadline with
                | Some limit ->
                    Some
                      (max 1
                         (int_of_float
                            ((limit -. Unix.gettimeofday ()) *. 1000.0)))
                | None -> None
              in
              let snapshot, timed_out =
                wait_worker name ~timeout_ms:remaining ~kill_on_timeout
              in
              if not timed_out then auto_commit_worker name;
              let snapshot =
                if timed_out then snapshot else worker_snapshot name
              in
              (match snapshot with
               | Json.Object fields ->
                   Json.Object
                     (fields
                     @ [
                         ("pid", num pid);
                         ("spawnMs", num spawn_ms);
                         ("timedOut", Json.Bool timed_out);
                       ])
               | other -> other))
      started
  in
  let count_state state =
    List.length
      (List.filter
         (fun result -> jstr "state" result = Some state)
         results)
  in
  let degraded =
    List.length
      (List.filter
         (fun result -> jstr "isolation" result = Some "degraded-shared")
         results)
  in
  let auto_init =
    List.length
      (List.filter
         (fun result -> jstr "isolation" result = Some "worktree-auto-init")
         results)
  in
  ignore
    (with_state (fun st ->
         ignore
           (append_board st ~channel:"swarm"
              ~kind:(if await then "wave-done" else "wave-spawned")
              ~text:
                (Printf.sprintf
                   "parallel wave %s: %d done, %d error, %d killed, %d \
                    running%s"
                   (if await then "joined" else "spawned (background)")
                   (count_state "done") (count_state "error")
                   (count_state "killed") (count_state "running")
                   ((if auto_init > 0 then
                       Printf.sprintf
                         ", %d worktree-auto-init (non-git dir auto git \
                          init)"
                         auto_init
                     else "")
                   ^ if degraded > 0 then
                       Printf.sprintf
                         ", %d degraded-shared (git unavailable, no \
                          worktree isolation)"
                         degraded
                     else ""))
              ~from_:"coordinator" ~to_:"" ~task_id:"" ~claim_ref:""
              ~meta:Json.Null);
         ((), true)));
  Json.Object
    [
      ("ok", Json.Bool true);
      ("background", Json.Bool (not await));
      ( "wave",
        Json.Object
          [
            ("total", num (List.length results));
            ("done", num (count_state "done"));
            ("error", num (count_state "error"));
            ("killed", num (count_state "killed"));
            ("running", num (count_state "running"));
            ("queued", num (count_state "queued"));
            ("degradedShared", num degraded);
            ("autoGitInit", num auto_init);
          ] );
      ( "note",
        str
          (if await then
             "joined with a capped wait; still-running workers keep \
              going and wake the coordinator on worker-done"
           else
             "workers running in background; coordinator is woken per \
              worker-done, then land with action land {all:true} or \
              pool.land {name}") );
      ("results", Json.Array results);
    ]

(* ---------- dispatch ---------- *)

(* Session-scoped by default: a coordinator sees its own
   workers; other sessions' (and legacy unbound) workers are
   counted, not listed as residue. scope:"all" is the
   explicit global view. No session in context (panel/CLI)
   keeps the global list, labelled scope "all". *)

(* ---------- fixed pool / scope / ledger / audit / efficiency ----------
   User 2027-01-01 swarm efficiency feedback: fixed workers
   reused by module, per-round explicit file list, coverage
   ledger (transcribed != verified), coordinator independent
   audit before land, registered interface contracts, branch
   isolation until audit passes, efficiency metrics with
   automatic adjustment hints. Empty delivery never counts. *)

let scoped_name_of input =
  match jstr_any [ "name"; "worker" ] input with
  | Some name -> name
  | None -> fail "swarm: this action needs a worker name"

let ledger_stats st =
  let count status =
    List.length
      (List.filter
         (fun entry -> jstr "status" entry = Some status)
         st.ledger)
  in
  Json.Object
    [
      ("total", num (List.length st.ledger));
      ("pending", num (count "pending"));
      ("transcribed", num (count "transcribed"));
      ("verified", num (count "verified"));
      ( "missingDeps",
        num
          (List.fold_left
             (fun acc entry ->
               acc
               + List.length
                   (Option.value (jarr "missingDeps" entry) ~default:[]))
             0 st.ledger) );
    ]

let record_round st (w : worker) ~files_done ~files_total =
  let queue_wait =
    match w.started_at with
    | Some started when w.queued_at > 0 && started >= w.queued_at ->
        started - w.queued_at
    | _ -> 0
  in
  let run_ms =
    match (w.started_at, w.finished_at) with
    | Some started, Some finished when finished >= started ->
        finished - started
    | Some started, _ -> max 0 (now_ms () - started)
    | _ -> 0
  in
  let entry =
    Json.Object
      [
        ("worker", str w.name);
        ("module", str w.module_name);
        ("round", num w.round_no);
        ("runId", num w.run_id);
        ("filesDone", num files_done);
        ("filesTotal", num files_total);
        ("queueWaitMs", num queue_wait);
        ("runMs", num run_ms);
        ("auditMs", num w.audit_ms);
        ("reused", Json.Bool (w.round_no > 1));
        ("emptyRetries", num w.empty_retries);
        ("at", num (now_ms ()));
      ]
  in
  (* replace same worker+run entry (report then audit) *)
  let kept =
    List.filter
      (fun e ->
        not
          (jstr "worker" e = Some w.name
          && jint "runId" e = Some w.run_id))
      st.rounds
  in
  let rounds = kept @ [ entry ] in
  let excess = List.length rounds - 200 in
  st.rounds <-
    (if excess > 0 then
       List.filteri (fun i _ -> i >= excess) rounds
     else rounds)

let efficiency_json st =
  let rounds = st.rounds in
  let sum field =
    List.fold_left
      (fun acc e -> acc + Option.value (jint field e) ~default:0)
      0 rounds
  in
  let files_done = sum "filesDone" in
  let files_total = sum "filesTotal" in
  let queue_wait = sum "queueWaitMs" in
  let run_ms = sum "runMs" in
  let audit_ms = sum "auditMs" in
  let reused =
    List.length
      (List.filter (fun e -> jbool "reused" e = Some true) rounds)
  in
  let idle_workers =
    List.length
      (List.filter
         (fun (w : worker) -> w.state = "idle" && w.fixed_slot > 0)
         st.workers)
  in
  let empty_workers =
    List.filter
      (fun (w : worker) -> w.delivery_status = "empty")
      st.workers
    |> List.map (fun (w : worker) -> w.name)
  in
  let completion_pct =
    if files_total = 0 then 100 else files_done * 100 / files_total
  in
  let suggestions = ref [] in
  let suggest text = suggestions := text :: !suggestions in
  if files_total > 0 && completion_pct < 50 then
    suggest
      "completion below 50%: shrink per-round file scope \
       (taskFileLimit) before adding workers";
  if run_ms > 0 && queue_wait > run_ms then
    suggest
      "queue wait exceeds run time: raise threads or reduce \
       concurrent dispatches (fewer, larger rounds on fixed pool)";
  if idle_workers > 0 && List.length rounds > 0 && reused = 0 then
    suggest
      "fixed workers idle while new workers are created: dispatch \
       by module affinity to reuse sessions/worktrees";
  if audit_ms > 0 && run_ms > 0 && audit_ms > run_ms / 2 then
    suggest
      "audit time is over half of run time: audit incrementally \
       per file batch instead of one end-of-round audit";
  if empty_workers <> [] then
    suggest
      ("empty deliveries (not counted): "
      ^ String.concat ", " empty_workers
      ^ " -- auto-retry asks for final text; if repeated, switch model");
  Json.Object
    [
      ("rounds", num (List.length rounds));
      ("filesDone", num files_done);
      ("filesTotal", num files_total);
      ("completionPct", num completion_pct);
      ("queueWaitMs", num queue_wait);
      ("runMs", num run_ms);
      ("auditMs", num audit_ms);
      ("reusedRounds", num reused);
      ("handoffCreations", num (List.length rounds - reused));
      ("idleFixedWorkers", num idle_workers);
      ("emptyDeliveries", Json.Array (List.map str empty_workers));
      ("suggestions", Json.Array (List.map str (List.rev !suggestions)));
      ("recentRounds", Json.Array rounds);
    ]

(* ---------- per-worker token usage (user 2027-01-01) ----------
   Each worker row carries In/Out/Reason/Cache/Cache rate/
   Cost/Steps from the host session.usage aggregate -- the
   same history pass and price book as the sidebar Token
   usage detail. The server part refreshes it (panel reads
   state only, no host round-trip on panel load); a worker
   with no session or no usage yet shows an em dash, never
   fabricated zeroes. Resume mapping: the live session_id
   wins, else the resume id the fixed worker will continue. *)

let worker_usage_session_id (w : worker) =
  if w.session_id <> "" then w.session_id else w.resume_session_id

let refresh_worker_usage ?(force = false) () =
  if host_calls_allowed () && host_session_enabled () then begin
    let now = now_ms () in
    let targets =
      transact (fun st ->
          ( List.filter_map
              (fun (w : worker) ->
                let session_id = worker_usage_session_id w in
                let fetched_at =
                  Option.value (jint "fetchedAt" w.usage) ~default:0
                in
                if
                  session_id <> ""
                  && (force || now - fetched_at >= 2000)
                then Some (w.name, session_id)
                else None)
              st.workers,
            false ))
    in
    List.iter
      (fun (name, session_id) ->
        match
          (try
             Plugin_sdk.call_host "session.usage"
               (Json.Object [ ("sessionID", str session_id) ])
           with exn -> Error (Printexc.to_string exn))
        with
        | Error _ -> ()
        | Ok result ->
            let usage =
              match result with
              | Json.Object fields ->
                  Json.Object
                    (("fetchedAt", num (now_ms ()))
                     :: List.remove_assoc "fetchedAt" fields)
              | other -> other
            in
            ignore
              (with_state (fun st ->
                   match find_worker st name with
                   | Some w
                     when worker_usage_session_id w = session_id ->
                       w.usage <- usage;
                       ((), true)
                   | _ -> ((), false))))
      targets
  end

let usage_row_json (w : worker) =
  let available = jbool "available" w.usage = Some true in
  let field name =
    if available then
      Json.Number
        (Printf.sprintf "%.6f"
           (Option.value (jfloat name w.usage) ~default:0.))
    else Json.Null
  in
  let cache_rate =
    if not available then Json.Null
    else
      let input = Option.value (jfloat "input" w.usage) ~default:0. in
      let cache_read =
        Option.value (jfloat "cacheRead" w.usage) ~default:0.
      in
      let cache_write =
        Option.value (jfloat "cacheWrite" w.usage) ~default:0.
      in
      let denom = input +. cache_read +. cache_write in
      if denom <= 0. then Json.Null
      else
        Json.Number
          (Printf.sprintf "%.4f" (cache_read *. 100. /. denom))
  in
  Json.Object
    [
      ("worker", str w.name);
      ("module", str w.module_name);
      ("state", str w.state);
      ("sessionID", str (worker_usage_session_id w));
      ("available", Json.Bool available);
      ( "steps",
        if available then
          num (Option.value (jint "steps" w.usage) ~default:0)
        else Json.Null );
      ("input", field "input");
      ("output", field "output");
      ("reasoning", field "reasoning");
      ("cacheRead", field "cacheRead");
      ("cacheWrite", field "cacheWrite");
      ("cacheRate", cache_rate);
      ( "costs",
        if available then
          Option.value (jarr "costs" w.usage) ~default:[]
          |> fun costs -> Json.Array costs
        else Json.Array [] );
    ]

(* Wave totals over available workers only, currencies kept
   separate, plus the ledger-verified unit cost (wave cost
   amortised over verified items; null when nothing is
   verified yet -- never a fabricated per-item price). *)
let usage_aggregate_json st =
  let rows = List.map usage_row_json st.workers in
  let available_workers =
    List.filter (fun (w : worker) -> jbool "available" w.usage = Some true)
      st.workers
  in
  let sum name =
    List.fold_left
      (fun acc (w : worker) ->
        acc +. Option.value (jfloat name w.usage) ~default:0.)
      0. available_workers
  in
  let steps =
    List.fold_left
      (fun acc (w : worker) ->
        acc + Option.value (jint "steps" w.usage) ~default:0)
      0 available_workers
  in
  let costs = ref [] in
  List.iter
    (fun (w : worker) ->
      List.iter
        (fun entry ->
          match (jstr "currency" entry, jfloat "amount" entry) with
          | Some currency, Some amount ->
              let prev =
                Option.value (List.assoc_opt currency !costs) ~default:0.
              in
              costs :=
                (currency, prev +. amount)
                :: List.remove_assoc currency !costs
          | _ -> ())
        (Option.value (jarr "costs" w.usage) ~default:[]))
    available_workers;
  let verified =
    List.length
      (List.filter
         (fun entry -> jstr "status" entry = Some "verified")
         st.ledger)
  in
  let fnum value = Json.Number (Printf.sprintf "%.6f" value) in
  let input = sum "input" in
  let cache_read = sum "cacheRead" in
  let cache_write = sum "cacheWrite" in
  let denom = input +. cache_read +. cache_write in
  Json.Object
    [
      ("workers", Json.Array rows);
      ( "wave",
        Json.Object
          [
            ("availableWorkers", num (List.length available_workers));
            ("totalWorkers", num (List.length st.workers));
            ("steps", num steps);
            ("input", fnum input);
            ("output", fnum (sum "output"));
            ("reasoning", fnum (sum "reasoning"));
            ("cacheRead", fnum cache_read);
            ("cacheWrite", fnum cache_write);
            ( "cacheRate",
              if denom <= 0. then Json.Null
              else fnum (cache_read *. 100. /. denom) );
            ( "costs",
              Json.Array
                (List.map
                   (fun (currency, amount) ->
                     Json.Object
                       [
                         ("currency", str currency);
                         ("amount", fnum amount);
                       ])
                   !costs) );
          ] );
      ("verifiedItems", num verified);
      ( "costPerVerified",
        if verified = 0 then Json.Null
        else
          Json.Array
            (List.map
               (fun (currency, amount) ->
                 Json.Object
                   [
                     ("currency", str currency);
                     ("amount", fnum (amount /. float_of_int verified));
                   ])
               !costs) );
    ]

let usage_action () =
  refresh_worker_usage ~force:true ();
  transact (fun st ->
      ( Json.Object
          [
            ("ok", Json.Bool true);
            ("usage", usage_aggregate_json st);
            ("ledgerStats", ledger_stats st);
          ],
        false ))


let fixed_pool_action input context =
  let modules =
    match jarr "modules" input with
    | Some items -> List.filter_map Json.as_string items
    | None -> (
        match jstr_any [ "module"; "affinity" ] input with
        | Some module_name -> [ module_name ]
        | None -> [])
  in
  let size =
    match jint "size" input with
    | Some n -> n
    | None ->
        if modules <> [] then List.length modules
        else
          transact (fun st -> (st.config.fixed_pool_size, false))
  in
  if size < 1 || size > 64 then
    fail "swarm: fixed pool size must be 1..64";
  let modules =
    if modules <> [] then modules
    else List.init size (fun i -> Printf.sprintf "fixed-%d" (i + 1))
  in
  if List.length modules > size && jint "size" input <> None then
    fail "swarm: modules (%d) exceed fixed pool size %d"
      (List.length modules) size;
  transact (fun st ->
      st.config.fixed_pool_size <- size;
      ((), true));
  let created = ref 0 in
  let reused = ref 0 in
  let workers =
    List.mapi
      (fun i module_name ->
        let existing =
          transact (fun st ->
              ( List.find_opt
                  (fun (w : worker) ->
                    w.module_name = module_name && w.state <> "retired")
                  st.workers
                |> Option.map (fun (w : worker) -> w.name),
                false ))
        in
        match existing with
        | Some name ->
            incr reused;
            transact (fun st ->
                (match find_worker st name with
                 | Some w -> w.fixed_slot <- i + 1
                 | None -> ());
                ((), true));
            worker_snapshot name
        | None ->
            incr created;
            (* prewarm: create idle with worktree now, so the
               first dispatch does not pay creation handoff *)
            let create_input =
              Json.Object
                ([
                   ("name", str module_name);
                   ("module", str module_name);
                   ("fixedSlot", num (i + 1));
                   ("spawn", Json.Bool false);
                 ]
                @ (match input with
                   | Json.Object fields ->
                       List.filter
                         (fun (key, _) ->
                           List.mem key
                             [ "repo"; "directory"; "model"; "tier";
                               "role"; "agent"; "branch"; "baseRef" ])
                         fields
                   | _ -> []))
            in
            let name, _pending = create_worker create_input context in
            worker_snapshot name)
      modules
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("fixedPoolSize", num size);
      ("created", num !created);
      ("reused", num !reused);
      ("workers", Json.Array workers);
      ( "note",
        str
          "fixed workers are prewarmed idle; dispatch with \
           module:<name> (no worker name) to reuse the same \
           session/worktree/branch each round" );
    ]

let scope_action input =
  let name = scoped_name_of input in
  let files = files_of_input input in
  if files = [] then
    fail "swarm: task.scope needs files:[repo-relative paths]";
  transact (fun st ->
      match find_worker st name with
      | None -> fail "swarm: no worker named %S" name
      | Some w ->
          w.files_scope <- validate_files_scope st.config files;
          w.file_report <- Json.Null;
          (match jstr_any [ "module"; "affinity" ] input with
           | Some module_name -> w.module_name <- module_name
           | None -> ());
          (* interface references must be registered first *)
          let refs =
            match jarr "interfaces" input with
            | Some items -> List.filter_map Json.as_string items
            | None -> []
          in
          List.iter
            (fun ref_name ->
              if
                not
                  (List.exists
                     (fun e -> jstr "name" e = Some ref_name)
                     st.interfaces)
              then
                fail
                  "swarm: interface %S is not registered; register it \
                   with interface.register before dispatch (workers \
                   must not invent cross-module contracts)"
                  ref_name)
            refs;
          touch w;
          ( Json.Object
              [
                ("ok", Json.Bool true);
                ("worker", worker_to_json ~cfg:st.config w);
                ("filesScope", Json.Array (List.map str w.files_scope));
              ],
            true ))

let apply_sparse_checkout name =
  (* Shared object pool is inherent to git worktree; sparse
     checkout additionally limits the working tree to the
     scoped directories when OPENCODE_SWARM_SPARSE=1. *)
  if env "OPENCODE_SWARM_SPARSE" = Some "1" then
    let target =
      transact (fun st ->
          ( (match find_worker st name with
             | Some w when w.worktree <> "" && w.files_scope <> [] ->
                 Some (w.worktree, w.files_scope)
             | _ -> None),
            false ))
    in
    match target with
    | None -> ()
    | Some (worktree, files) ->
        let dirs =
          List.map Filename.dirname files
          |> List.sort_uniq String.compare
        in
        ignore (git worktree [ "sparse-checkout"; "init"; "--cone" ]);
        ignore
          (git worktree ("sparse-checkout" :: "set" :: dirs))

let report_action input =
  let name = scoped_name_of input in
  let items =
    match jarr "items" input with
    | Some items -> items
    | None -> fail "swarm: task.report needs items:[{file,status}]"
  in
  let parsed =
    List.map
      (fun item ->
        let file =
          match jstr "file" item with
          | Some file -> file
          | None -> fail "swarm: task.report item needs file"
        in
        let status =
          match jstr "status" item with
          | Some ("done" | "partial" | "not-started" as status) -> status
          | _ ->
              fail
                "swarm: task.report status for %S must be \
                 done|partial|not-started"
                file
        in
        (file, status, item))
      items
  in
  let snapshot, files_done, files_total, worktree, scope =
    transact (fun st ->
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w ->
            if w.delivery_status = "empty" then
              fail
                "swarm: worker %S has an empty delivery (done with \
                 no final text); it does not count -- wait for the \
                 auto-retry or re-dispatch before reporting coverage"
                name;
            if w.files_scope = [] then
              fail
                "swarm: worker %S has no file scope; set task.scope \
                 or dispatch with files:[...] first"
                name;
            List.iter
              (fun (file, _, _) ->
                if not (List.mem file w.files_scope) then
                  fail
                    "swarm: report file %S is outside worker %S scope \
                     [%s]; out-of-scope work is not counted"
                    file name (String.concat ", " w.files_scope))
              parsed;
            let missing =
              List.filter
                (fun file ->
                  not (List.exists (fun (f, _, _) -> f = file) parsed))
                w.files_scope
            in
            if missing <> [] then
              fail
                "swarm: task.report must cover every scoped file; \
                 missing: %s (mark not-started explicitly)"
                (String.concat ", " missing);
            w.file_report <- Json.Array items;
            let done_count =
              List.length
                (List.filter (fun (_, status, _) -> status = "done") parsed)
            in
            record_round st w ~files_done:done_count
              ~files_total:(List.length w.files_scope);
            ignore
              (append_board st ~channel:"swarm" ~kind:"task-report"
                 ~text:
                   (Printf.sprintf
                      "worker %s round %d report: %d/%d files done"
                      name w.round_no done_count
                      (List.length w.files_scope))
                 ~from_:name ~to_:"coordinator" ~task_id:""
                 ~claim_ref:""
                 ~meta:
                   (Json.Object
                      [
                        ("structuredDelivery", Json.Bool true);
                        ("worker", str name);
                        ("round", num w.round_no);
                        ("generation", num w.generation);
                        ("filesDone", num done_count);
                        ("filesTotal", num (List.length w.files_scope));
                        ("items", Json.Array items);
                      ]));
            touch w;
            ( ( worker_to_json ~cfg:st.config w,
                done_count,
                List.length w.files_scope,
                w.worktree,
                w.files_scope ),
              true ))
  in
  (* incremental submit: commit scoped files now, do not
     wait for the whole batch/round to land *)
  let committed =
    if jbool "commit" input = Some true && worktree <> "" then begin
      let code, output = git worktree ("add" :: "--" :: scope) in
      if code <> 0 then
        fail "swarm: scoped git add failed in %s: %s" worktree output;
      refuse_staged_sensitive worktree;
      let staged_code, _ =
        git worktree [ "diff"; "--cached"; "--quiet" ]
      in
      if staged_code = 0 then ""
      else begin
        let code, output =
          run_capture (git_bin ())
            (git_identity_args worktree
            @ [ "-C"; worktree; "commit"; "-m";
                Printf.sprintf "swarm: %s round scoped files" name ])
        in
        if code <> 0 then
          fail "swarm: scoped commit failed for %S: %s" name output;
        let _, sha = git worktree [ "rev-parse"; "HEAD" ] in
        String.trim sha
      end
    end
    else ""
  in
  Json.Object
    [
      ("ok", Json.Bool true);
      ("worker", snapshot);
      ("filesDone", num files_done);
      ("filesTotal", num files_total);
      ("committedSha", str committed);
    ]

let ledger_action input =
  let entries =
    match jarr "entries" input with
    | Some entries -> entries
    | None -> (
        match Json.find "entry" input with
        | Some entry -> [ entry ]
        | None -> [])
  in
  transact (fun st ->
      List.iter
        (fun entry ->
          let upstream =
            match jstr "upstream" entry with
            | Some value -> value
            | None -> fail "swarm: ledger entry needs upstream"
          in
          let target =
            match jstr "target" entry with
            | Some value -> value
            | None -> fail "swarm: ledger entry needs target"
          in
          let status =
            match jstr "status" entry with
            | Some ("pending" | "transcribed" | "verified" as status) ->
                status
            | Some other ->
                fail
                  "swarm: ledger status %S must be \
                   pending|transcribed|verified"
                  other
            | None -> "pending"
          in
          (* verified is coordinator-audited equivalence, not
             worker self-report; empty delivery never counts *)
          (if status = "verified" then
             match jstr "worker" entry with
             | Some worker_name -> (
                 match find_worker st worker_name with
                 | Some w
                   when w.audit_status = "passed"
                        && w.delivery_status <> "empty" ->
                     ()
                 | Some _ ->
                     fail
                       "swarm: ledger verified for %S needs worker %S \
                        audit passed with a real delivery first \
                        (transcribed != verified)"
                       upstream worker_name
                 | None ->
                     fail "swarm: ledger worker %S not in pool"
                       worker_name)
             | None ->
                 fail
                   "swarm: ledger verified entry needs worker with a \
                    passed audit");
          let normalized =
            Json.Object
              [
                ("upstream", str upstream);
                ( "upstreamFunction",
                  str
                    (Option.value (jstr "upstreamFunction" entry)
                       ~default:"") );
                ("target", str target);
                ("status", str status);
                ("worker", str (Option.value (jstr "worker" entry) ~default:""));
                ("sha", str (Option.value (jstr "sha" entry) ~default:""));
                ( "missingDeps",
                  Json.Array
                    (Option.value (jarr "missingDeps" entry) ~default:[]) );
                ("updatedAt", num (now_ms ()));
              ]
          in
          st.ledger <-
            normalized
            :: List.filter
                 (fun e ->
                   not
                     (jstr "upstream" e = Some upstream
                     && jstr "target" e = Some target))
                 st.ledger)
        entries;
      ( Json.Object
          [
            ("ok", Json.Bool true);
            ("ledger", Json.Array st.ledger);
            ("stats", ledger_stats st);
          ],
        entries <> [] ))

let interface_action input =
  let name = jstr "name" input in
  let definition = jstr_any [ "definition"; "contract"; "signature" ] input in
  transact (fun st ->
      (match (name, definition) with
       | Some name, Some definition -> (
           match
             List.find_opt (fun e -> jstr "name" e = Some name) st.interfaces
           with
           | Some existing
             when jstr "definition" existing <> Some definition ->
               fail
                 "swarm: interface %S already registered with a \
                  different definition (%S); workers must use the \
                  registered contract, not invent their own -- \
                  update it explicitly with force:true"
                 name
                 (Option.value (jstr "definition" existing) ~default:"")
           | _ ->
               if jbool "force" input = Some true then
                 st.interfaces <-
                   List.filter
                     (fun e -> jstr "name" e <> Some name)
                     st.interfaces;
               if
                 not
                   (List.exists
                      (fun e -> jstr "name" e = Some name)
                      st.interfaces)
               then
                 st.interfaces <-
                   Json.Object
                     [
                       ("name", str name);
                       ("definition", str definition);
                       ( "owner",
                         str (Option.value (jstr "owner" input) ~default:"") );
                       ("updatedAt", num (now_ms ()));
                     ]
                   :: st.interfaces)
       | Some _, None ->
           fail "swarm: interface.register needs definition"
       | _ -> ());
      ( Json.Object
          [
            ("ok", Json.Bool true);
            ("interfaces", Json.Array st.interfaces);
          ],
        name <> None ))

let changed_files_of (w : worker) =
  let dirty =
    if w.worktree = "" || not (Sys.file_exists w.worktree) then []
    else
      let code, status = git w.worktree [ "status"; "--porcelain" ] in
      if code <> 0 then []
      else
        String.split_on_char '\n' status
        |> List.filter_map (fun line ->
               (* git helper trims the whole output, so the
                  first porcelain line may lose its leading
                  space: parse by last space / rename arrow *)
               let line = String.trim line in
               if line = "" then None
               else
                 match String.rindex_opt line ' ' with
                 | Some i ->
                     Some
                       (String.sub line (i + 1)
                          (String.length line - i - 1))
                 | None -> Some line)
  in
  let committed =
    if w.repo = "" || w.branch = "" then []
    else
      let code, base =
        git w.repo [ "merge-base"; "HEAD"; w.branch ]
      in
      if code <> 0 then []
      else
        let code, names =
          git w.repo
            [ "diff"; "--name-only"; String.trim base ^ ".." ^ w.branch ]
        in
        if code <> 0 then []
        else
          String.split_on_char '\n' names
          |> List.map String.trim
          |> List.filter (fun f -> f <> "")
  in
  List.sort_uniq String.compare (dirty @ committed)

let audit_action input =
  let name = scoped_name_of input in
  let started = now_ms () in
  let snapshot =
    transact (fun st ->
        match find_worker st name with
        | None -> fail "swarm: no worker named %S" name
        | Some w -> ((w, st.ledger, st.interfaces), false))
  in
  let w, ledger, interfaces = snapshot in
  let changed = changed_files_of w in
  let out_of_scope =
    if w.files_scope = [] then []
    else List.filter (fun f -> not (List.mem f w.files_scope)) changed
  in
  let reported_done =
    match w.file_report with
    | Json.Array items ->
        List.filter_map
          (fun item ->
            if jstr "status" item = Some "done" then jstr "file" item
            else None)
          items
    | _ -> []
  in
  let omissions =
    List.filter
      (fun file -> not (List.mem file reported_done))
      w.files_scope
  in
  let pending_ledger =
    List.filter
      (fun e ->
        jstr "worker" e = Some name && jstr "status" e = Some "pending")
      ledger
    |> List.filter_map (fun e -> jstr "upstream" e)
  in
  (* simplification markers in added lines of the branch diff *)
  let simplified =
    if w.repo = "" || w.branch = "" then []
    else
      let code, base = git w.repo [ "merge-base"; "HEAD"; w.branch ] in
      if code <> 0 then []
      else
        let code, diff =
          git w.repo [ "diff"; String.trim base ^ ".." ^ w.branch ]
        in
        if code <> 0 then []
        else
          String.split_on_char '\n' diff
          |> List.filter (fun line ->
                 String.length line > 1 && line.[0] = '+'
                 && List.exists (contains (lowercase line))
                      [ "todo"; "fixme"; "not implemented"; "stub";
                        "placeholder"; "simplified" ])
          |> List.map (fun line -> utf8_truncate line 120)
  in
  let interface_conflicts =
    let seen = Hashtbl.create 16 in
    List.filter_map
      (fun e ->
        match (jstr "name" e, jstr "definition" e) with
        | Some n, Some d -> (
            match Hashtbl.find_opt seen n with
            | Some prev when prev <> d -> Some n
            | _ ->
                Hashtbl.replace seen n d;
                None)
        | _ -> None)
      interfaces
  in
  let problems =
    (if w.delivery_status = "empty" then [ "empty delivery" ] else [])
    @ List.map (fun f -> "out-of-scope: " ^ f) out_of_scope
    @ List.map (fun f -> "not done: " ^ f) omissions
    @ List.map (fun f -> "ledger pending: " ^ f) pending_ledger
    @ List.map (fun f -> "simplification marker: " ^ f) simplified
    @ List.map (fun f -> "interface conflict: " ^ f) interface_conflicts
  in
  let passed = problems = [] in
  let audit_ms = max 0 (now_ms () - started) in
  let tip =
    if w.repo <> "" && w.branch <> "" then
      let code, sha = git w.repo [ "rev-parse"; "--verify"; w.branch ] in
      if code = 0 then String.trim sha else ""
    else ""
  in
  transact (fun st ->
      match find_worker st name with
      | None -> fail "swarm: no worker named %S" name
      | Some worker ->
          worker.audit_status <- (if passed then "passed" else "failed");
          worker.audit_note <- String.concat "; " problems;
          worker.audit_at <- now_ms ();
          worker.audit_run_id <- worker.run_id;
          worker.audit_sha <- tip;
          worker.audit_ms <- audit_ms;
          record_round st worker
            ~files_done:(List.length reported_done)
            ~files_total:(List.length worker.files_scope);
          ignore
            (append_board st ~channel:"swarm" ~kind:"audit"
               ~text:
                 (Printf.sprintf "audit %s %s (%dms)%s" name
                    worker.audit_status audit_ms
                    (if problems = [] then ""
                     else ": " ^ String.concat "; " problems))
               ~from_:"coordinator" ~to_:name ~task_id:"" ~claim_ref:""
               ~meta:Json.Null);
          touch worker;
          ( Json.Object
              [
                ("ok", Json.Bool true);
                ("worker", worker_to_json ~cfg:st.config worker);
                ("auditPassed", Json.Bool passed);
                ("problems", Json.Array (List.map str problems));
                ("changedFiles", Json.Array (List.map str changed));
                ("outOfScope", Json.Array (List.map str out_of_scope));
                ("omissions", Json.Array (List.map str omissions));
                ("auditMs", num audit_ms);
                ("efficiency", efficiency_json st);
              ],
            true ))

let efficiency_action () =
  refresh_worker_usage ();
  transact (fun st ->
      ( Json.Object
          [
            ("ok", Json.Bool true);
            ("usage", usage_aggregate_json st);
            ("efficiency", efficiency_json st);
            ("ledgerStats", ledger_stats st);
            ("config", config_to_json st.config);
          ],
        false ))


let pool_list input context =
  refresh_host_workers ();
  refresh_worker_usage ();
  (try promote_queued () with _ -> ());
  let scope_session =
    match jstr "scope" input with
    | Some "all" -> None
    | _ -> (
        match jstr "sessionID" context with
        | Some id when id <> "" -> Some id
        | _ -> None)
  in
  transact (fun st ->
      let dirty = refresh_all_local st in
      let visible, other =
        match scope_session with
        | None -> (st.workers, 0)
        | Some id ->
            List.partition
              (fun (w : worker) -> w.coordinator_session_id = id)
              st.workers
            |> fun (own, rest) -> (own, List.length rest)
      in
      ( Json.Object
          [
            ("ok", Json.Bool true);
            ( "scope",
              str
                (match scope_session with
                 | Some _ -> "session"
                 | None -> "all") );
            ( "scopeSessionID",
              str (Option.value scope_session ~default:"") );
            ("otherSessionWorkers", num other);
            ("workers", Json.Array (List.map (worker_to_json ~cfg:st.config) visible));
            ( "retiredNames",
              Json.Array (List.map str st.retired_names) );
            ("config", config_to_json st.config);
            ("ledger", Json.Array st.ledger);
            ("ledgerStats", ledger_stats st);
            ("interfaces", Json.Array st.interfaces);
            ("efficiency", efficiency_json st);
            ("usage", usage_aggregate_json st);
            ("allocationRules", allocation_rules_json);
            ("statePath", str (state_path ()));
            ("locale", str (i18n_locale ()));
          ],
        dirty ))

let pool_add input context =
  let name, pending = create_worker input context in
  let prompt = prompt_text input in
  match prompt with
  | Some prompt when jbool "spawn" input <> Some false ->
      let pid =
        if pending then 0
        else
          start_run ?parent_session_id:(jstr "sessionID" context) name
            input prompt
      in
      let await =
        Option.value (jbool "await" input) ~default:false
      in
      if await then
        let snapshot, timed_out =
          wait_worker name ~timeout_ms:(Some (join_timeout_ms input))
            ~kill_on_timeout:
              (Option.value (jbool "killOnTimeout" input) ~default:false)
        in
        if not timed_out then auto_commit_worker name;
        Json.Object
          [
            ("ok", Json.Bool true);
            ("worker", (if timed_out then snapshot else worker_snapshot name));
            ("pid", num pid);
            ("timedOut", Json.Bool timed_out);
          ]
      else
        Json.Object
          [
            ("ok", Json.Bool true);
            ("worker", worker_snapshot name);
            ("pid", num pid);
          ]
  | _ ->
      Json.Object
        [ ("ok", Json.Bool true); ("worker", worker_snapshot name) ]

let name_of input =
  match jstr_any [ "name"; "worker" ] input with
  | Some name -> name
  | None -> fail "swarm: this action needs a worker name"

let normalize_action input =
  let raw =
    match jstr "action" input with
    | Some action -> action
    | None -> fail "swarm: missing action (try action:\"help\")"
  in
  let action =
    raw |> lowercase
    |> String.map (fun c -> if c = ' ' || c = '_' || c = '-' then '.' else c)
  in
  let action =
    match jstr_any [ "op"; "subaction" ] input with
    | Some op when not (contains action ".") ->
        action ^ "." ^ lowercase op
    | _ -> action
  in
  match action with
  | "add" -> "pool.add"
  | "kill" -> "pool.kill"
  | "interrupt" -> "pool.interrupt"
  | "gate" -> "pool.gate"
  | "retry" -> "pool.retry"
  | "retire" -> "pool.retire"
  | "list" | "status" | "pool" | "pool.status" -> "pool.list"
  | "post" -> "board.post"
  | "claim" -> "board.claim"
  | "review" -> "board.review"
  | "log" | "workflow.log" -> "board.post"
  | "agent" -> "workflow.agent"
  | "land" | "merge" -> "pool.land"
  | "parallel" -> "workflow.parallel"
  | "settings" | "config.get" -> "config"
  | other -> other

let help_json =
  Json.Object
    [
      ("ok", Json.Bool true);
      ( "actions",
        Json.Array
          (List.map str
             [
               "pool.add {name?,prompt?,role?,model?,tier?,kind?,repo?,worktree?,branch?,baseRef?,await?,spawn?,queue?} (pool full queues pending-pool unless queue:false; retired name auto-increments foo-2)";
               "pool.kill {name}";
               "pool.gate {name,gate:review|test|acceptance,status:passed|failed|changes-requested|pending,note?,by?,evidence?/testOutput?,file?,line?,classification?:test-error|product-error,reassign?,planChange?} (land gates, config gates requireReview/requireTest/requireAcceptance default off, maxRounds default 3; fail/changes needs precise evidence, test fail needs classification, same reviewer re-reviews until loop cap then change reviewer/plan, new changes clear old approve)";
               "pool.interrupt {name} (stop run, keep worktree+changes) / pool.retry {name,prompt?,recreateWorktree?} (re-dispatch same worktree; running worker interrupted first)";
               "pool.retire {name,removeWorktree?,force?} (name burned, next use auto-increments; dirty unlanded worktree kept unless force:true)";
               "pool.list {scope? session|all} (default: this coordinator session only)";
               "board.post {text,channel?,kind?,from?,to?,taskId?,meta?,dedupeKey?} (workflow log = kind log; dedupeKey post is idempotent)";
               "board.claim {taskId,from?,repo?} (git refs/claims/<taskId>)";
               "board.review {taskId?,verdict:approve|reject|changes|comment,text,from?}";
               "board.list {channel?,kind?,limit?,sinceSeq?} (sinceSeq cursor: only newer entries + nextSince/hasMore, no duplicate notifications)";
               "schedule {id?,atEpochMs|delayMs,event,channel?} / schedule.list / schedule.cancel {id}";
               "quota {providerID?}";
               "usage (per-worker In/Out/Reason/Cache/rate/Cost/Steps + wave totals + cost per verified ledger item; unavailable shown as em dash)";
               "workflow.agent {name?,prompt,role?,model?,tier?,background?,timeoutMs?}";
               "workflow.parallel {tasks:[{name?,prompt,...}],await?,timeoutMs?} (spawn wave, background by default; await joins capped)";
               "pool.land {name,force?,ignoreUntracked?,stash?,autoRetire?,removeWorktree?,deleteBranch?} / land {names:[...]|all:true (this session; scope:all global),target?,push?,force?,precheck?,partial?} (done+retired branches land, force:true also error/killed/idle; batch merge-tree conflict precheck, all-or-nothing unless partial:true; after verified land auto-retire+worktree/branch cleanup unless autoRetire:false; worktree kept until land)";
               "config / config.set {maxWorkers?,threads? (0..64 concurrency cap, 0=unlimited; /swarm-threads),models:{coordinator,worker,reviewer},tiers:{cheap,standard,strong},fixedPoolSize? (default 3),taskFileLimit? (default 8 files/round),requireAudit? (default true)}";
               "pool.fixed {modules:[...],size?,repo?,model?} (prewarm fixed workers; dispatch module:<name> without name reuses same session/worktree/branch)";
               "dispatch files:[...] / task.scope {name,files,interfaces?} (explicit per-round file list, limit enforced; out-of-scope changes blocked at audit/land)";
               "task.report {name,items:[{file,status:done|partial|not-started}],commit?} (must cover every scoped file; commit:true incremental scoped commit; empty delivery cannot report)";
               "ledger {entries:[{upstream,upstreamFunction?,target,status:pending|transcribed|verified,worker,sha?,missingDeps?}]} (verified needs passed audit + real delivery; transcribed != verified)";
               "interface.register {name,definition,owner?,force?} / interface.list (conflicting redefinition refused)";
               "audit.run {name} (coordinator independent check: out-of-scope/omissions/ledger pending/simplification markers/interface conflicts/empty delivery; land blocked until passed for scoped/fixed workers)";
               "efficiency (rounds, files done/total, completion%, queue wait, run/audit ms, reuse vs handoff creations, empty deliveries, adjustment suggestions)";
             ]) );
      ("allocationRules", allocation_rules_json);
      ( "toolPriority",
        str
          "swarm and sa_vm_run layer, they do not conflict: \
           single-task reads/writes/commands prefer sa_vm_run \
           when present; multi-task parallel work is dispatched \
           with swarm first and each worker then prefers \
           sa_vm_run inside its worktree. Workers cannot \
           dispatch nested swarm waves (board/log/claim/review \
           only)." );
      ("statePath", str (state_path ()));
    ]

(* Host board/wakeup events: append to the local board (dedupe
   worker-done by sessionID+state) so the panel and the next
   coordinator tool call see the wakeup without polling. The
   coordinator session itself is woken by the host notice.
   Completion and wakeup events also advance the queued
   dispatch queue synchronously here: emit_event is a host
   request, so the host services the session.spawn reverse
   RPC promotion issues -- the queue no longer waits for the
   coordinator's next tool call to move. Promotion refresh
   stays local (host_calls_allowed false outside handle):
   the settled worker is already recorded from the event,
   and a session.status round-trip per running worker would
   eat the host's emit_event timeout. *)
let on_host_event event =
  try
    match jstr "type" event with
    | Some "board.message" ->
        let kind = Option.value (jstr "kind" event) ~default:"message" in
        let text = Option.value (jstr "text" event) ~default:"" in
        let meta =
          Option.value (Json.find "meta" event) ~default:Json.Null
        in
        ignore
          (with_state (fun st ->
               let duplicate =
                 (* own mirrored post echoes back via subscription *)
                 (match meta with
                  | Json.Object fields -> List.mem_assoc "localSeq" fields
                  | _ -> false)
                 || (match jstr_any [ "eventId"; "dedupeKey" ] meta with
                     | Some key ->
                         List.exists
                           (fun (entry : board_entry) ->
                             jstr_any [ "eventId"; "dedupeKey" ] entry.meta
                             = Some key)
                           st.board
                     | None -> false)
                 || kind = "worker-done"
                    && List.exists
                         (fun (entry : board_entry) ->
                           entry.kind = "worker-done"
                           && (match jstr "sessionID" meta with
                               | Some _ ->
                                   (* identified completion: dedupe
                                      on session+run only. Same text
                                      from a later run/session is a
                                      new notification, and the state
                                      label may differ (done vs
                                      killed under killRequested). *)
                                   jstr "sessionID" entry.meta
                                   = jstr "sessionID" meta
                                   && (match
                                         ( jint "taskRunId" entry.meta,
                                           jint "taskRunId" meta )
                                       with
                                       | Some a, Some b -> a = b
                                       (* host meta carries no
                                          taskRunId, the refresh
                                          entry does: same session
                                          is the same completion *)
                                       | _ -> true)
                               | None -> entry.text = text))
                         st.board
               in
               (* board dedupe must not skip settling the
                  pool record: a redelivered worker-done (or
                  one whose first delivery raced the
                  sessionID recording) is still terminal
                  evidence (audit R5) *)
               let settled = ref false in
               if not duplicate then
                 ignore
                   (append_board st
                      ~channel:
                        (Option.value (jstr "channel" event)
                           ~default:"swarm")
                      ~kind ~text ~from_:"host" ~to_:"coordinator"
                      ~task_id:"" ~claim_ref:"" ~meta);
               (* host child settled: settle the pool record
                  here too, so pool.list (local-only) and
                  auto-commit/land see done without a host
                  session.status round-trip per worker *)
               (if kind = "worker-done" then
                  match (jstr "sessionID" meta, jstr "state" meta) with
                  | Some session_id, Some state ->
                      List.iter
                        (fun (w : worker) ->
                          if
                            w.session_id = session_id && w.state = "running"
                            && (match jint "taskRunId" meta with
                                | Some run_id -> run_id = w.run_id
                                | None -> true)
                          then begin
                            w.state <-
                              (if w.kill_requested then "killed"
                               else if state = "done" then "done"
                               else "error");
                            w.finished_at <- Some (now_ms ());
                            touch w;
                            settled := true
                          end)
                        st.workers
                  | _ -> ());
               ((), (not duplicate) || !settled)));
        if kind = "worker-done" && jstr "state" meta = Some "done" then
          (match jstr "sessionID" meta with
           | Some session_id ->
               let names =
                 transact (fun st ->
                     ( List.filter_map
                         (fun (w : worker) ->
                           if
                             w.session_id = session_id && w.state = "done"
                             && (match jint "taskRunId" meta with
                                 | Some run_id -> run_id = w.run_id
                                 | None -> true)
                           then Some (w.name, w.run_id)
                           else None)
                         st.workers,
                       false ))
               in
               List.iter
                 (fun (name, run_id) ->
                   auto_commit_worker ~expected_run:run_id name)
                 names
           | None -> ());
        (* Any terminal worker-done (done/error/killed, even a
           redelivery) frees a threads slot: promote queued
           dispatches now, inside this event, instead of
           waiting for the next tool call. *)
        if kind = "worker-done" then
          (try promote_queued () with _ -> ())
    | Some "wakeup" ->
        let id = Option.value (jstr "id" event) ~default:"" in
        (* Host event payload is the object registered with
           wakeup.schedule ({text, channel, scheduleId}) or a
           bare string from a host-internal schedule. *)
        let payload = Json.find "event" event in
        let text =
          match payload with
          | Some (Json.String text) when text <> "" -> text
          | Some ((Json.Object _) as object_) -> (
              match jstr_any [ "text"; "message" ] object_ with
              | Some text -> text
              | None -> "scheduled wakeup")
          | _ -> "scheduled wakeup"
        in
        ignore
          (with_state (fun st ->
               (* Dedupe against the local tick: whichever of
                  host timer / tick fires first marks the
                  schedule fired and appends the one board
                  entry; the other sees fired and skips. An
                  unknown id (host-internal wakeup) appends
                  as before. *)
               let sched =
                 if id = "" then None
                 else
                   List.find_opt
                     (fun (s : schedule) -> s.id = id)
                     st.schedules
               in
               match sched with
               | Some sched when sched.fired -> ((), false)
               | Some sched ->
                   sched.fired <- true;
                   ignore
                     (append_board st ~channel:sched.channel
                        ~kind:"wakeup"
                        ~text:
                          (if sched.event <> "" then sched.event
                           else text)
                        ~from_:"swarm" ~to_:"coordinator" ~task_id:""
                        ~claim_ref:""
                        ~meta:
                          (Json.Object
                             [
                               ("scheduleId", str sched.id);
                               ("atEpochMs", num sched.at_ms);
                             ]));
                   ((), true)
               | None ->
                   ignore
                     (append_board st ~channel:"swarm" ~kind:"wakeup"
                        ~text ~from_:"host" ~to_:"coordinator"
                        ~task_id:"" ~claim_ref:"" ~meta:Json.Null);
                   ((), true)));
        (* A wakeup is also a queue-advance point: a slot may
           have freed out-of-band (another process settling a
           worker) with no completion event of its own. *)
        (try promote_queued () with _ -> ())
    | _ -> ()
  with _ -> ()

(* Is the caller itself a swarm worker? Host child sessions
   are recognised by their sessionID in the pool record;
   subprocess workers carry OPENCODE_SWARM_WORKER in the
   environment their plugin host inherits. Workers keep
   board/log/claim/review/list (progress reporting) but may
   not dispatch nested waves, land, kill, or reconfigure --
   dispatch is the coordinator's layer, sa_vm_run is the
   worker's own execution layer. *)
let caller_is_worker context =
  env "OPENCODE_SWARM_WORKER" <> None
  ||
  match jstr "sessionID" context with
  | None -> false
  | Some session_id ->
      transact (fun st ->
          ( List.exists
              (fun (w : worker) ->
                w.session_id <> "" && w.session_id = session_id)
              st.workers,
            false ))

let worker_allowed_action = function
  | "help" | "pool.list" | "board.post" | "board.claim"
  | "board.review" | "board.list" | "quota" | "config"
  | "task.report" | "task.scope" | "ledger" | "ledger.list"
  | "interface.list" | "efficiency" | "usage" -> true
  | _ -> false

let handle ~input ~context =
  let saved_host_calls = host_calls_allowed () in
  set_host_calls_allowed true;
  Fun.protect
    ~finally:(fun () -> set_host_calls_allowed saved_host_calls)
    (fun () ->
  try
    ensure_board_subscription ();
    tick ();
    (try promote_queued () with _ -> ());
    let action = normalize_action input in
    if
      (not (worker_allowed_action action))
      && jbool "panel" context <> Some true
      && caller_is_worker context
    then
      fail
        "swarm: workers do not dispatch nested swarm work \
         (action %s is coordinator-only); do your own task, \
         preferring sa_vm_run when available, and report via \
         workflow.log/board.post"
        action;
    let result =
      match action with
      | "help" -> help_json
      | "pool.add" -> pool_add input context
      | "pool.kill" ->
          let snapshot, warning =
            kill_or_retire (name_of input) ~retire:false
              ~remove_worktree:false ()
          in
          (try promote_queued () with _ -> ());
          Json.Object
            [
              ("ok", Json.Bool true);
              ("worker", snapshot);
              ("warning", str warning);
            ]
      | "pool.interrupt" ->
          let snapshot, settled = interrupt_worker (name_of input) in
          (try promote_queued () with _ -> ());
          Json.Object
            [
              ("ok", Json.Bool true);
              ("worker", snapshot);
              ("hostSettled", Json.Bool settled);
              ( "note",
                str
                  "interrupted; worktree and uncommitted changes kept,                    pool.retry re-dispatches in the same worktree" );
            ]
      | "pool.retry" ->
          let name, pid, interrupted_first, worktree =
            retry_worker input context
          in
          Json.Object
            [
              ("ok", Json.Bool true);
              ("worker", worker_snapshot name);
              ("pid", num pid);
              ("interruptedFirst", Json.Bool interrupted_first);
              ("worktree", str worktree);
            ]
      | "pool.retire" ->
          let snapshot, warning =
            kill_or_retire (name_of input) ~retire:true
              ~remove_worktree:
                (Option.value (jbool "removeWorktree" input) ~default:false)
              ~force:(jbool "force" input = Some true)
              ()
          in
          (* retiring frees a pool slot *)
          (try promote_queued () with _ -> ());
          Json.Object
            [
              ("ok", Json.Bool true);
              ("worker", snapshot);
              ("warning", str warning);
            ]
      | "pool.gate" -> gate_action input context
      | "pool.list" -> pool_list input context
      | "board.post" ->
          (* workflow log is a board post with kind log *)
          let input =
            match jstr "action" input with
            | Some raw
              when contains (lowercase raw) "log"
                   && jstr "kind" input = None -> (
                match input with
                | Json.Object fields ->
                    Json.Object (("kind", str "log") :: fields)
                | other -> other)
            | _ -> input
          in
          board_post input
      | "board.claim" -> board_claim input context
      | "board.review" -> board_review input
      | "board.list" -> board_list input
      | "schedule" | "schedule.add" -> schedule_action input
      | "schedule.list" ->
          schedule_action (Json.Object [])
      | "schedule.cancel" -> schedule_cancel input
      | "quota" -> quota_action input
      | "workflow.agent" -> agent_action input context
      | "workflow.parallel" -> parallel_action input context
      | "pool.land" | "workflow.land" | "land" -> land_action input context
      | "pool.fixed" | "fixed" -> fixed_pool_action input context
      | "task.scope" | "pool.scope" ->
          let result = scope_action input in
          (try apply_sparse_checkout (scoped_name_of input) with _ -> ());
          result
      | "task.report" | "pool.report" -> report_action input
      | "ledger" | "ledger.add" | "ledger.list" -> ledger_action input
      | "interface.register" | "interface.list" | "interface" ->
          interface_action input
      | "audit.run" | "audit" | "pool.audit" -> audit_action input
      | "efficiency" | "pool.efficiency" -> efficiency_action ()
      | "usage" | "pool.usage" | "tokens" -> usage_action ()
      | "config" -> config_get ()
      | "config.set" ->
          let result = config_set input in
          (try promote_queued () with _ -> ());
          result
      | other ->
          fail
            "swarm: unknown action %S (try action:\"help\"; actions: \
             pool.add/kill/interrupt/retry/retire/list, board.post/claim/review/list, \
             schedule, quota, workflow.agent/parallel/log, pool.land, config)"
            other
    in
    Ok result
  with
  | Swarm_error message -> Error message
  | exn -> Error ("swarm: " ^ Printexc.to_string exn))
