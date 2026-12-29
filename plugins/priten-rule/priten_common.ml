(* priten-rule plugin shell (user 2026-12-29): the old
   feature set is deleted whole -- no 100-call counting, no
   stopping, no HANDOFF.md auto-handoff, no AGENTS.md
   generation, no config/state file reads or writes, no
   threshold/model/auto-spawn/agents subcommands, no
   default-on switch, no blue P indicator.

   What remains is only the package shell: the
   /priten-rule slash panel stating plainly that there is
   currently no function and that auto-follow-up
   （自动追问） arrives in a later section. Nothing here
   touches the filesystem, the network, hooks, tools, the
   system prompt, or tool descriptions. Old state files
   (priten-rule.json / priten-rule-state.json) are left
   alone; the user may delete them by hand. *)

let shell_lines =
  [
    "priten-rule: 当前无功能（安全壳）。";
    "旧功能已全部删除：不计数、不停止、不写 HANDOFF.md、";
    "不生成 AGENTS.md、不读写任何配置/状态文件。";
    "自动追问功能即将到来，后续小节实现；";
    "在那之前本插件不注册 hook、不注册工具、无指示器。";
    "旧状态文件 priten-rule.json / priten-rule-state.json";
    "不会被自动删除，可手动删除。";
  ]

let shell_text = String.concat "\n" shell_lines

let removed_message arg =
  "priten-rule: '" ^ arg
  ^ "' 已删除。旧功能（计数/交接/AGENTS.md/threshold/model/"
  ^ "auto-spawn/agents/on/off）全部移除，当前无功能，"
  ^ "自动追问即将到来。/priten-rule 打开说明面板。"

let usage =
  "usage: /priten-rule [status]（当前无功能，自动追问即将到来）"
