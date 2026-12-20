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

Known remaining gaps (not claimed 1:1): header shimmer sweep
(600ms delay/1s/4s, `summary_shimmer.rs`), reasoning-title
working header with 3.5s sampling, exec command `  │ `
continuation rows, exploring aggregation (`• Explored` +
Read/Search/List), plan/approval/patch cells, pending-input
preview sections, context-left percentage (host snapshot has
token totals, not context window), Ansi256/16 color downgrade,
mouse-wheel scroll (terminal scrollback), transcript pager.
