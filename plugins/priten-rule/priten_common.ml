(* priten-rule plugin: auto-follow-up （自动追问， user
   2026-12-29, after 0.1.214). Every [interval] completed
   assistant rounds (default 5) a custom model the user
   picks generates one follow-up question from the recent
   context; it is sent as a labelled user message
   ([priten 自动追问] ...) and the main model answers
   normally. Default off, per session, manually enabled in
   the /priten-rule (alias /priten-auto) panel, never
   persisted: closing/deleting the session, a restart, or
   a new session starts off; counting lives in host memory.

   Cost shape: generation is one side call to the chosen
   cheap model; the answer is a normal main-model turn.
   The panel states this before enabling. Enabling is
   probe-gated like /cxu-save (hand-typed provider/model,
   model name unrestricted, provider must resolve in
   opencode.json / host catalog; cxu relay entries sync
   into opencode.json). A failed probe refuses to enable,
   error verbatim.

   The old feature set stays deleted: no 100-call counting,
   no stopping, no HANDOFF.md, no AGENTS.md generation, no
   threshold/model/auto-spawn/agents subcommands, no
   config/state file writes. Old state files
   (priten-rule.json / priten-rule-state.json) are never
   read or deleted automatically; delete them by hand. *)

let default_interval = 5
let default_max_consecutive = 3
let label = "[priten 自动追问]"

let valid_interval n = n >= 1 && n <= 100
let valid_max_consecutive n = n >= 1 && n <= 20

(* provider/model split at the first '/'; model ids may
   contain further slashes and are never whitelist-checked. *)
let parse_model text =
  let text = String.trim text in
  match String.index_opt text '/' with
  | Some at when at > 0 && at < String.length text - 1 ->
      let provider = String.sub text 0 at in
      let model =
        String.sub text (at + 1) (String.length text - at - 1)
      in
      if String.trim provider = "" || String.trim model = "" then None
      else Some (provider, model)
  | _ -> None

let removed_message arg =
  "priten-rule: '" ^ arg
  ^ "' 已删除。旧功能（计数/交接/AGENTS.md/threshold/model/"
  ^ "auto-spawn/agents）全部移除。自动追问：/priten-rule "
  ^ "打开面板，/priten-rule on provider/model 开启，"
  ^ "/priten-rule off 关闭，/priten-rule status 查看。"

let usage =
  "usage: /priten-rule [on [provider/model]|off|status|\
   interval <n>|max <n>|test provider/model]（自动追问，\
   默认关、per-session、不持久化）"

let about_text =
  "自动追问 auto-follow-up：每间隔 N 轮大模型回答（默认 \
   5 轮），用你选的自定义模型根据最近上下文自动生成一个\
   追问，作为带 [priten 自动追问] 标注的用户消息发出，\
   主模型正常回答。\n\n\
   成本：生成是一次便宜模型 side call（只带最近上下文\
   节选）；回答是主模型正常回合。间隔越小、连续上限越大，\
   额外花费越多。\n\n\
   默认关、per-session 手动开、不持久化：关/删对话清、\
   重启清、新对话默认关，计数只在内存。开启前先探针测试\
   自定义模型（手输 provider/model，模型名不限制）；探针\
   失败不开启，错误原样显示。\n\n\
   计数规则：interval = 每 N 个完成回合触发一次（默认 \
   5，1-100）。只数成功完成的 assistant 回合；压缩/错误/\
   打断轮不计数；自动追问的回答本身计入下一周期。改 \
   interval 不清当前计数（超过新值钳到新值、下一回合到\
   期）；重新 Test & enable 清零计数。\n\n\
   护栏：到期时若有手动输入排队/steer、或用户打断，本轮\
   暂停且计数清零（下一周期重新数满 N，不会下一轮补发）；\
   生成失败不发、计数清零（错误留在 status note）；重复\
   问题不发、计数清零。max consecutive = 无手动回合时最\
   多连续自动追问几次（默认 3，1-20），手动发一轮清零连\
   续计数，达上限后等手动回合。蓝 P 指示器显示开启状态\
   与计数进度（如 P 2/3），/icon-mean 有说明；\
   /priten-rule status 看计数与上次暂停/失败原因。\n\n\
   旧状态文件 priten-rule.json / priten-rule-state.json \
   不会被自动删除，可手动删除；本插件不读写它们。"

(* opencode.json location, same resolution as cxu:
   OPENCODE_CONFIG, else OPENCODE_CONFIG_DIR, else
   XDG_CONFIG_HOME/opencode, else ~/.config/opencode. *)
let config_dir () =
  match Sys.getenv_opt "OPENCODE_CONFIG_DIR" with
  | Some dir when dir <> "" -> dir
  | _ -> (
      match Sys.getenv_opt "XDG_CONFIG_HOME" with
      | Some dir when dir <> "" -> Filename.concat dir "opencode"
      | _ ->
          let home =
            Option.value (Sys.getenv_opt "HOME") ~default:""
          in
          Filename.concat
            (Filename.concat home ".config")
            "opencode")

(* Global i18n (user 2026-12-29): follow /cxu-lang. Locale
   from OPENCODE_LOCALE, else the shared cxu-lang.json store
   ("codex-ultra.locale"), aliases cn/zh-Hans -> zh,
   tc/zh-Hant/zh-HK -> zh-TW. Panel copy ships zh/en (zh-TW
   shares zh); other locales fall back to English per key,
   same caliber as cxu packs. *)
let locale () =
  let normalize raw =
    match String.lowercase_ascii (String.trim raw) with
    | "zh" | "zh-cn" | "zh-hans" | "cn" -> "zh"
    | "zh-tw" | "zh-hant" | "zh-hk" | "tc" -> "zh"
    | "en" | "en-us" | "en-gb" -> "en"
    | other -> other
  in
  match Sys.getenv_opt "OPENCODE_LOCALE" with
  | Some raw when String.trim raw <> "" -> normalize raw
  | _ -> (
      let path = Filename.concat (config_dir ()) "cxu-lang.json" in
      match
        (try
           let ic = open_in_bin path in
           let text =
             Fun.protect
               ~finally:(fun () -> close_in_noerr ic)
               (fun () ->
                 let buf = Buffer.create 256 in
                 (try
                    while true do
                      Buffer.add_channel buf ic 256
                    done
                  with End_of_file -> ());
                 Buffer.contents buf)
           in
           match Json.parse text with
           | Ok json -> Some json
           | Error _ -> None
         with _ -> None)
      with
      | Some json -> (
          match Json.find "codex-ultra.locale" json with
          | Some (Json.String raw) -> normalize raw
          | _ -> "en")
      | None -> "en")

let tr key fallback =
  if locale () <> "zh" then fallback
  else
    match key with
    | "title" -> "priten 自动追问"
    | "statusOff" -> "状态：关"
    | "chooseModel" -> "选择模型…"
    | "chooseDesc" ->
        "catalog 已启用 + opencode.json（cxu relay），或自定义 \
         provider/model"
    | "chooseTitle" -> "priten 自动追问 · 选择模型"
    | "filter" -> "筛选模型"
    | "custom" -> "✎ 自定义 provider/model…"
    | "customDesc" -> "任意 provider/model，模型名不限"
    | "customCategory" -> "自定义"
    | "testCurrent" -> "测试当前模型"
    | "turnOff" -> "关闭自动追问"
    | "turnOffDesc" -> "停止本会话自动追问"
    | "about" -> "关于自动追问（成本/护栏）"
    | _ -> fallback

let opencode_config_path () =
  match Sys.getenv_opt "OPENCODE_CONFIG" with
  | Some path when path <> "" -> path
  | _ -> Filename.concat (config_dir ()) "opencode.json"

let read_json_file path =
  try
    let ic = open_in_bin path in
    let text =
      Fun.protect
        ~finally:(fun () -> close_in_noerr ic)
        (fun () ->
          let buf = Buffer.create 4096 in
          (try
             while true do
               Buffer.add_channel buf ic 4096
             done
           with End_of_file -> ());
          Buffer.contents buf)
    in
    match Json.parse text with Ok json -> Some json | Error _ -> None
  with _ -> None

(* Choose-from candidates: provider models declared in
   opencode.json (cxu relay groups sync there). Hand-typed
   custom provider/model remains the first-class entry. *)
let config_candidates () =
  match read_json_file (opencode_config_path ()) with
  | Some config -> (
      match Json.find "provider" config with
      | Some (Json.Object providers) ->
          providers
          |> List.concat_map (fun (provider, entry) ->
                 match Json.find "models" entry with
                 | Some (Json.Object models) ->
                     List.map
                       (fun (model, _) ->
                         (provider ^ "/" ^ model, "opencode.json"))
                       models
                 | _ -> [])
      | _ -> [])
  | None -> []
