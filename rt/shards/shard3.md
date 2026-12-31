# Shard 3 coverage (copy phase, no compile/run/proof)

Baseline ococ 0.1.249 (4ebe0aa3). Method: mechanical first-copy port preserving
every declaration, body, comment and string; structure/names/types/operators
converted per rt/CONTRACT.md; bin/main.ml hand-ported with all 315 lib module
declarations. RT-TODO marks constructs the compile loop must revisit
(match/function arm closing, try->Result, cons/pipe, labelled params, lazy,
local rec, exception/module-signature shapes). RT-STUB = external/Gc/signal
stubs that panic loud. No behaviour dropped silently; counts below are
marker occurrences in target files.

## bin/main.ml (67 lines)
- targets: rt/src/main.rt (400)
- RT-STUB (2): Sys.set_signal sigpipe ignore (no std equivalent pinned yet); set_binary_mode_in/out stdin/stdout/stderr (Windows CRT)
- RT-TODO markers: 1

## lib/acp.ml (3548 lines)
- targets: rt/src/acp.rt (10), rt/src/acp/p01.rt (880), rt/src/acp/p02.rt (879), rt/src/acp/p03.rt (877), rt/src/acp/p04.rt (599)
- RT-STUB (0): none
- RT-TODO markers: 358

## lib/agent.ml (828 lines)
- targets: rt/src/agent.rt (777)
- RT-STUB (0): none
- RT-TODO markers: 64

## lib/ai_executor.ml (532 lines)
- targets: rt/src/ai_executor.rt (511)
- RT-STUB (0): none
- RT-TODO markers: 66

## lib/ai_request_transport.ml (106 lines)
- targets: rt/src/ai_request_transport.rt (104)
- RT-STUB (0): none
- RT-TODO markers: 19

## lib/browser_connection.ml (1827 lines)
- targets: rt/src/browser_connection.rt (6), rt/src/browser_connection/p01.rt (877), rt/src/browser_connection/p02.rt (780)
- RT-STUB (0): none
- RT-TODO markers: 192

## lib/browser_stream_mux.ml (1017 lines)
- targets: rt/src/browser_stream_mux.rt (6), rt/src/browser_stream_mux/p01.rt (867), rt/src/browser_stream_mux/p02.rt (64)
- RT-STUB (0): none
- RT-TODO markers: 69

## lib/browser_stream_wire.ml (332 lines)
- targets: rt/src/browser_stream_wire.rt (335)
- RT-STUB (0): none
- RT-TODO markers: 6

## lib/claude_agent_proc.ml (443 lines)
- targets: rt/src/claude_agent_proc.rt (465)
- RT-STUB (0): none
- RT-TODO markers: 86

## lib/completions.ml (87 lines)
- targets: rt/src/completions.rt (48)
- RT-STUB (0): none
- RT-TODO markers: 6

## lib/console_watch.ml (2090 lines)
- targets: rt/src/console_watch.rt (8), rt/src/console_watch/p01.rt (795), rt/src/console_watch/p02.rt (872), rt/src/console_watch/p03.rt (291)
- RT-STUB (0): none
- RT-TODO markers: 201

## lib/decision.ml (1096 lines)
- targets: rt/src/decision.rt (6), rt/src/decision/p01.rt (881), rt/src/decision/p02.rt (63)
- RT-STUB (0): none
- RT-TODO markers: 129

## lib/event_logger.ml (48 lines)
- targets: rt/src/event_logger.rt (54)
- RT-STUB (0): none
- RT-TODO markers: 2

## lib/file_preview.ml (878 lines)
- targets: rt/src/file_preview.rt (4), rt/src/file_preview/p01.rt (831)
- RT-STUB (0): none
- RT-TODO markers: 84

## lib/gc_policy.ml (373 lines)
- targets: rt/src/gc_policy.rt (414)
- RT-STUB (4): external malloc_tune = "ocaml_opencode_malloc_tune"; external malloc_trim = "ocaml_opencode_malloc_trim"; external trim_file_text = "ocaml_opencode_trim_file_text"; external trim_file_data = "ocaml_opencode_trim_file_data"
- RT-TODO markers: 21

## lib/mcp_wiring.ml (3028 lines)
- targets: rt/src/mcp_wiring.rt (10), rt/src/mcp_wiring/p01.rt (849), rt/src/mcp_wiring/p02.rt (876), rt/src/mcp_wiring/p03.rt (868), rt/src/mcp_wiring/p04.rt (168)
- RT-STUB (0): none
- RT-TODO markers: 257

## lib/media_limit_wire.ml (231 lines)
- targets: rt/src/media_limit_wire.rt (216)
- RT-STUB (0): none
- RT-TODO markers: 18

## lib/mime.ml (476 lines)
- targets: rt/src/mime.rt (454)
- RT-STUB (0): none
- RT-TODO markers: 19

## lib/mini_live.ml (4353 lines)
- targets: rt/src/mini_live.rt (12), rt/src/mini_live/p01.rt (882), rt/src/mini_live/p02.rt (873), rt/src/mini_live/p03.rt (845), rt/src/mini_live/p04.rt (877), rt/src/mini_live/p05.rt (418)
- RT-STUB (0): none
- RT-TODO markers: 300

## lib/models_catalog.ml (3729 lines)
- targets: rt/src/models_catalog.rt (10), rt/src/models_catalog/p01.rt (863), rt/src/models_catalog/p02.rt (789), rt/src/models_catalog/p03.rt (873), rt/src/models_catalog/p04.rt (879)
- RT-STUB (0): none
- RT-TODO markers: 330

## lib/oauth_page.ml (192 lines)
- targets: rt/src/oauth_page.rt (196)
- RT-STUB (0): none
- RT-TODO markers: 16

## lib/priten_auto.ml (295 lines)
- targets: rt/src/priten_auto.rt (305)
- RT-STUB (0): none
- RT-TODO markers: 22

## lib/provider_env.ml (165 lines)
- targets: rt/src/provider_env.rt (170)
- RT-STUB (0): none
- RT-TODO markers: 14

## lib/provider_responses.ml (2270 lines)
- targets: rt/src/provider_responses.rt (8), rt/src/provider_responses/p01.rt (831), rt/src/provider_responses/p02.rt (665), rt/src/provider_responses/p03.rt (573)
- RT-STUB (0): none
- RT-TODO markers: 206

## lib/push_sender.ml (751 lines)
- targets: rt/src/push_sender.rt (692)
- RT-STUB (0): none
- RT-TODO markers: 76

## lib/server_seed.ml (1066 lines)
- targets: rt/src/server_seed.rt (6), rt/src/server_seed/p01.rt (869), rt/src/server_seed/p02.rt (97)
- RT-STUB (0): none
- RT-TODO markers: 93

## lib/session_environment.ml (20 lines)
- targets: rt/src/session_environment.rt (28)
- RT-STUB (0): none
- RT-TODO markers: 0

## lib/stats_debug.ml (1627 lines)
- targets: rt/src/stats_debug.rt (6), rt/src/stats_debug/p01.rt (879), rt/src/stats_debug/p02.rt (620)
- RT-STUB (0): none
- RT-TODO markers: 141

## lib/store_wiring.ml (627 lines)
- targets: rt/src/store_wiring.rt (601)
- RT-STUB (0): none
- RT-TODO markers: 86

## lib/subscription_models.ml (1185 lines)
- targets: rt/src/subscription_models.rt (6), rt/src/subscription_models/p01.rt (777), rt/src/subscription_models/p02.rt (309)
- RT-STUB (0): none
- RT-TODO markers: 78

## lib/tool_bash.ml (1343 lines)
- targets: rt/src/tool_bash.rt (6), rt/src/tool_bash/p01.rt (798), rt/src/tool_bash/p02.rt (434)
- RT-STUB (0): none
- RT-TODO markers: 103

## lib/tool_cd_classify.ml (603 lines)
- targets: rt/src/tool_cd_classify.rt (530)
- RT-STUB (0): none
- RT-TODO markers: 60

## lib/tui_dialog.ml (4888 lines)
- targets: rt/src/tui_dialog.rt (14), rt/src/tui_dialog/p01.rt (877), rt/src/tui_dialog/p02.rt (682), rt/src/tui_dialog/p03.rt (876), rt/src/tui_dialog/p04.rt (856), rt/src/tui_dialog/p05.rt (609), rt/src/tui_dialog/p06.rt (508)
- RT-STUB (0): none
- RT-TODO markers: 353

## lib/tui_feature.ml (2634 lines)
- targets: rt/src/tui_feature.rt (8), rt/src/tui_feature/p01.rt (856), rt/src/tui_feature/p02.rt (867), rt/src/tui_feature/p03.rt (726)
- RT-STUB (0): none
- RT-TODO markers: 233

## lib/tui_indicator.ml (141 lines)
- targets: rt/src/tui_indicator.rt (140)
- RT-STUB (0): none
- RT-TODO markers: 8

## lib/tui_message.ml (15187 lines)
- targets: rt/src/tui_message.rt (40), rt/src/tui_message/p01.rt (850), rt/src/tui_message/p02.rt (631), rt/src/tui_message/p03.rt (804), rt/src/tui_message/p04.rt (626), rt/src/tui_message/p05.rt (875), rt/src/tui_message/p06.rt (454), rt/src/tui_message/p07.rt (804), rt/src/tui_message/p08.rt (806), rt/src/tui_message/p09.rt (350), rt/src/tui_message/p10.rt (860), rt/src/tui_message/p11.rt (703), rt/src/tui_message/p12.rt (804), rt/src/tui_message/p13.rt (227), rt/src/tui_message/p14.rt (856), rt/src/tui_message/p15.rt (823), rt/src/tui_message/p16.rt (855), rt/src/tui_message/p17.rt (879), rt/src/tui_message/p18.rt (880), rt/src/tui_message/p19.rt (293)
- RT-STUB (0): none
- RT-TODO markers: 1366

## lib/tui_program_status.ml (413 lines)
- targets: rt/src/tui_program_status.rt (384)
- RT-STUB (0): none
- RT-TODO markers: 28

## lib/v1_migration.ml (2464 lines)
- targets: rt/src/v1_migration.rt (8), rt/src/v1_migration/p01.rt (768), rt/src/v1_migration/p02.rt (855), rt/src/v1_migration/p03.rt (584)
- RT-STUB (0): none
- RT-TODO markers: 197

## lib/video_generation.ml (730 lines)
- targets: rt/src/video_generation.rt (678)
- RT-STUB (0): none
- RT-TODO markers: 68

## lib/web_shell_snapshot.ml (47 lines)
- targets: rt/src/web_shell_snapshot.rt (50)
- RT-STUB (0): none
- RT-TODO markers: 0

## lib/websocket.ml (262 lines)
- targets: rt/src/websocket.rt (260)
- RT-STUB (0): none
- RT-TODO markers: 13

## lib/x25519.ml (227 lines)
- targets: rt/src/x25519.rt (231)
- RT-STUB (0): none
- RT-TODO markers: 1

## Totals
- source files: 42/42, source lines: 62226
- target files: 111, target lines: 57129, all <1000 lines: yes (checked)
- RT-STUB total: 6, RT-TODO total: 5390
- remaining: none
