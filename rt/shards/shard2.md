# shard 2 coverage (copy phase, no compile/run/proof/-O3)

Baseline ococ 0.1.249 4ebe0aa3. Assigned 36 files, 62207 source lines.
Complete: 36/36 sources, 103 target .rt files, 60812 target lines,
every target <1000 lines (verified by line count). RT-STUB occurrences 6
= 3 stub fns; RT-TODO occurrences 848 (includes header/category summary
lines, not only sites). No compile/run/proof performed.

| source | src lines | target files | target lines | RT-STUB occ | RT-TODO occ |
|---|---:|---:|---:|---:|---:|
| lib/ai_http_runtime.ml | 808 | 1 | 892 | 0 | 3 |
| lib/aisdk_native.ml | 1015 | 2 | 737 | 0 | 9 |
| lib/browser_rpc.ml | 2192 | 3 | 1511 | 0 | 30 |
| lib/browser_tools.ml | 2449 | 3 | 1392 | 0 | 84 |
| lib/bun_path.ml | 57 | 1 | 101 | 0 | 1 |
| lib/claude_agent.ml | 2029 | 4 | 2075 | 2 | 91 |
| lib/codemode.ml | 1088 | 2 | 769 | 0 | 32 |
| lib/codemode_fetch.ml | 187 | 1 | 256 | 0 | 1 |
| lib/codemode_path.ml | 481 | 1 | 734 | 0 | 1 |
| lib/codemode_schema.ml | 613 | 1 | 805 | 0 | 1 |
| lib/command_service.ml | 76 | 1 | 130 | 0 | 0 |
| lib/config_update.ml | 310 | 1 | 423 | 0 | 1 |
| lib/connect_exec.ml | 641 | 1 | 686 | 0 | 3 |
| lib/flag_service.ml | 170 | 1 | 273 | 0 | 0 |
| lib/free_models.ml | 521 | 1 | 659 | 0 | 1 |
| lib/fuzzy.ml | 1052 | 3 | 865 | 0 | 27 |
| lib/generation.ml | 337 | 1 | 404 | 0 | 1 |
| lib/instruction_builtins.ml | 119 | 1 | 168 | 2 | 1 |
| lib/media_limit.ml | 698 | 1 | 791 | 0 | 1 |
| lib/message_json.ml | 1240 | 3 | 874 | 0 | 25 |
| lib/mini_service.ml | 2624 | 4 | 1898 | 0 | 72 |
| lib/port_owner.ml | 256 | 1 | 333 | 0 | 1 |
| lib/provider_compact.ml | 769 | 1 | 692 | 0 | 7 |
| lib/provider_refresh.ml | 41 | 1 | 63 | 0 | 0 |
| lib/pty_protocol.ml | 67 | 1 | 126 | 0 | 0 |
| lib/qr.ml | 416 | 1 | 696 | 0 | 1 |
| lib/repository_cache.ml | 231 | 1 | 348 | 0 | 2 |
| lib/runner_multistep.ml | 223 | 1 | 460 | 0 | 1 |
| lib/state_group.ml | 135 | 1 | 284 | 0 | 0 |
| lib/tool_edit.ml | 1356 | 3 | 927 | 0 | 66 |
| lib/tool_namespace.ml | 1462 | 3 | 1066 | 0 | 16 |
| lib/tui.ml | 1771 | 3 | 1310 | 0 | 57 |
| lib/tui_app.ml | 35087 | 45 | 36718 | 2 | 296 |
| lib/tui_slash.ml | 363 | 1 | 243 | 0 | 1 |
| lib/turn.ml | 876 | 2 | 657 | 0 | 10 |
| lib/worktree_wire.ml | 447 | 1 | 446 | 0 | 5 |

## RT-STUB list (3 stub fns, loud panic bodies)
- rt/src/instruction_builtins.rt: Unix.localtime
- rt/src/claude_agent/p01.rt: unix_localtime (Unix.localtime)
- rt/src/tui_app/p22.rt: rt_stub_sys_set_signal (Sys.set_signal SIGUSR1;
  note original try/with may catch the panic as Err fallback)

## RT-TODO main classes
Unannotated param/return types (generics/RtUnknown placeholders),
recursive local fn captures as closures, optional/default args positional,
cons-pattern tail as slice, polymorphic variants, unknown record-literal
types, try/exception -> Result/catch_unwind shapes, Unix error/flag as
string, globals as OnceLock<Mutex>, top-level initializers needing a
startup call, String.sub byte-slice sites. Per-file counts in table;
site markers in the .rt files.

## tui_app stitching notes
35087 src -> index rt/src/tui_app.rt (89) + p01-p44. Segments:
1-9002, 9003-17852, 17853-27000, 27001-35087 EOF, no gap.
step_term_event (25935-34119) split across p32/p33/p34+ with loud
RT-TODO stitch panics; dispatch_command split a/b + wrapper (p17/p18);
tick/tick_part2 (p20/p21). Cross-part helper/ref/poly-variant conventions
differ between segment translators (RtRef=Arc<Mutex> in p22 helpers vs
OnceLock<Mutex> accessors in p01; poly variants as &'static str in p01
vs guessed enum paths later) — compile phase must unify, noted in files.
