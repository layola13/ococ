# Codex TUI parity — item-by-item vs codex-rs/tui

Renderer: `frontend.ml` (the plugin's own TUI process; the host
only forwards state snapshots and paints returned lines).
Reference: openai/codex `codex-rs/tui/src/` (read-only checkout).

| Item | Codex (evidence) | Before (descriptor) | Now |
|---|---|---|---|
| Gutter | 2 cols everywhere (`ui_consts.rs:10-11`) | prefixes only | 2-col gutter all cells/composer |
| Header | blank, `  >_ OpenAI Codex (vX)`, dir 5-space dim, no border/model (`history_cell/session.rs:381-405`) | `>_ Muse` + model/agent line | exact; home-relative dir |
| Getting started | dim line + /init /status /permissions /model /review (`session.rs:238-270`) | missing | exact list |
| User cell | `› ` bold dim, filled block, blank rows above/below (`messages.rs:240-285`) | `› ` plain | filled block + blank rows |
| Assistant | `• ` dim, continuations 2 spaces (`messages.rs:539-560`) | same prefix | exact + blank separator |
| Reasoning | `• ` dim, whole cell dim+italic (`messages.rs:404-435`) | prefix only | dim+italic |
| Error | `■ `, continuations column 0, all red (`notices.rs:368-376`) | `■ ` + indent | exact |
| Tool/exec | bullet green/red bold, `  └ ` output dim, `… +n lines (ctrl+t…)` (`exec_cell/render.rs:517-646`) | `• ` plain | green bullet, └ output, truncation hint, ctrl+t expands |
| Composer | frameless filled, blank rows, `›` col 0 first row, text col 2, placeholder `Ask Codex to do anything` dim (`chat_composer.rs:4897-4965`) | `› ` + placeholder | exact; shell `!` light-red; multiline wrap, 6-row window |
| Footer | 1 row, 2-col margins, left hints / right statusline (`footer.rs:659-720`) | `? for shortcuts · /opencode to exit` | `? for shortcuts` / `tab to queue message` / `esc to interrupt` / `ctrl+c again to quit`; right `model · ~/dir` cyan/green |
| Working | `• Working (12s • esc to interrupt)`, parens dim, bullet blink 600ms (`status_indicator_widget.rs:315-410`, `motion.rs:105-116`) | static label, no elapsed | elapsed timer + blink + dim parens |
| Accent | dark `#63A8F8` (`style.rs:22-31`) | `#3b82f6` | `#63A8F8` |
| Shortcuts overlay | `?` overlay, `Keyboard shortcuts` (`shortcut_overlay.rs:236-333`) | missing | ctrl+p overlay (host owns `?` typing) |
| Keys | Enter steer, Tab queue, Esc interrupt, Ctrl+T transcript (`keymap.rs:2062-2145`) | host defaults | Enter/Tab/Esc via host engine semantics; ctrl+t transcript in renderer |

Parity round 2 (codexparity2) closed the former gap list:

| Item | Codex (evidence) | Now |
|---|---|---|
| Header shimmer | summary shimmer 600ms delay, 1s sweep/4s, fade 0.1s, reveal 0.74s, soft edge 2 (`summary_shimmer.rs:22-82`) | exact formula on working header; non-truecolor = dim |
| Reasoning working header | title extraction + 3.5s sampling, handoff fade/reveal (`status_indicator_widget.rs:52,146-195`, `header.rs`) | sampled title replaces Working; immediate when no palette |
| Exec continuations | `  │ ` rows capped 2 + `… +N lines`, output 3-row preview + `+N lines (⌃t…)` (`exec_cell/render.rs:562-620`) | exact; Ran/Running titles, green bullet |
| Exploring | adjacent Read/Search/List aggregate, `• Explored`, merged reads (`exec_cell/render.rs:372-507`) | exact aggregation in settled/live batches |
| Plan cell | `• Updated Plan`, ✔ crossed/dim, □ accent in-progress, □ dim pending (`history_cell/plans.rs:272-340`) | exact from todowrite detail |
| Approval cell | `✔ You approved codex to run {cmd} this time` (`history_cell/approvals.rs`) | rendered from host approval snapshot |
| Patch cell | `• Edited {path} (+N -M)`, diff rows with tint bg (`diff_render.rs:435-505`) | exact header/counts/rows (10-row preview) |
| Pending preview | steer/queued sections, `↳` entries, 3-line cap, edit hint (`pending_input_preview.rs:89-186`) | exact sections from pendingTexts snapshot |
| Context left | 12k baseline formula, `{p}% context left` (`token_usage.rs:54-68`, `footer.rs:950-968`) | exact formula in statusline |
| Ansi downgrade | Ansi256 = xterm 16..255 CIE76 nearest; Ansi16 = named/reset (`terminal_palette.rs:17-47`) | exact quantization; named-color fallback |
| Transcript pager | ctrl+t overlay `/ T R A N S C R I P T /`, body h-5, status+hints, ↑/↓/pgup/pgdn/home/end/q (`pager_overlay/transcript.rs:111-186`) | modal pager via generic host modal keys |

Still not claimed: bash syntax highlighting in exec head,
exploring exit suffixes, plan proposed-block markdown,
approval decision history persistence, patch syntax highlight /
hunk ⋮ rows, search/select/copy pager modes, mouse-wheel
scroll (host scrollback), header shimmer palette detection
(assumes dark fg/bg), context-left uses cumulative tokens
(host snapshot) not last-step usage.
