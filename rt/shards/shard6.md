# Shard 6 coverage (copy phase, no compile/run/proof)

Assignment: 43 source files, 62,220 source lines (rt/MAP.tsv shard=6).
Result: 43/43 copied, 137 target .rt files, 73,720 target lines, every .rt <1000 lines (max 991).
Marker counts below are grep counts of RT-STUB / RT-TODO in target files: 70 / 1,736 total.
Note: mcp/tui_plugin_js/provider_error/session_blob/image_decode/save_limit were mechanical copies retaining OCaml body shapes with per-site RT-TODO (800 of the TODOs); tui_wiring p05-p14 are fragments of the single 6,620-line run fn to stitch in compile phase (842 TODOs). Other groups are semantic translations with cross-module shapes guessed per contract, to align in compile/fix loop.

| source | source lines | target files (lines) | RT-STUB markers | RT-TODO markers |
|---|---:|---|---:|---:|
| lib/ai_async_tools.ml | 502 | rt/src/ai_async_tools.rt (599) | 0 | 1 |
| lib/ai_core.ml | 3060 | rt/src/ai_core.rt (16), rt/src/ai_core/p01.rt (710), rt/src/ai_core/p02.rt (707), rt/src/ai_core/p03.rt (593), rt/src/ai_core/p04.rt (991), rt/src/ai_core/p05.rt (675), rt/src/ai_core/p06.rt (730), rt/src/ai_core/p07.rt (390) | 0 | 2 |
| lib/ai_job_outcomes.ml | 213 | rt/src/ai_job_outcomes.rt (267) | 0 | 1 |
| lib/blob_store.ml | 709 | rt/src/blob_store.rt (657) | 0 | 3 |
| lib/codemode_agents_wire.ml | 763 | rt/src/codemode_agents_wire.rt (864) | 0 | 2 |
| lib/codemode_ocaml.ml | 1180 | rt/src/codemode_ocaml.rt (5), rt/src/codemode_ocaml/p01.rt (765), rt/src/codemode_ocaml/p02.rt (653) | 0 | 3 |
| lib/config_watch.ml | 195 | rt/src/config_watch.rt (230) | 0 | 0 |
| lib/debug_log.ml | 263 | rt/src/debug_log.rt (268) | 2 | 2 |
| lib/drive_ui.ml | 288 | rt/src/drive_ui.rt (427) | 0 | 4 |
| lib/embedding.ml | 898 | rt/src/embedding.rt (5), rt/src/embedding/p01.rt (481), rt/src/embedding/p02.rt (553) | 0 | 2 |
| lib/generate_ops.ml | 5860 | rt/src/generate_ops.rt (17), rt/src/generate_ops/p01.rt (801), rt/src/generate_ops/p02.rt (771), rt/src/generate_ops/p03.rt (778), rt/src/generate_ops/p04.rt (667), rt/src/generate_ops/p05.rt (759), rt/src/generate_ops/p06.rt (749), rt/src/generate_ops/p07.rt (778), rt/src/generate_ops/p08.rt (963) | 5 | 22 |
| lib/html_entities.ml | 2145 | rt/src/html_entities.rt (10), rt/src/html_entities/p01.rt (722), rt/src/html_entities/p02.rt (714), rt/src/html_entities/p03.rt (751) | 0 | 0 |
| lib/image_decode.ml | 428 | rt/src/image_decode.rt (443) | 0 | 15 |
| lib/image_resize.ml | 641 | rt/src/image_resize.rt (853) | 0 | 1 |
| lib/image_web_preview.ml | 159 | rt/src/image_web_preview.rt (262) | 0 | 2 |
| lib/instructions.ml | 4818 | rt/src/instructions.rt (17), rt/src/instructions/p01.rt (952), rt/src/instructions/p02.rt (990), rt/src/instructions/p03.rt (698), rt/src/instructions/p04.rt (705), rt/src/instructions/p05.rt (684), rt/src/instructions/p06.rt (758), rt/src/instructions/p07.rt (672), rt/src/instructions/p08.rt (495) | 0 | 4 |
| lib/keyed_mutex.ml | 115 | rt/src/keyed_mutex.rt (153) | 0 | 0 |
| lib/mcp.ml | 4348 | rt/src/mcp.rt (14), rt/src/mcp/p01.rt (807), rt/src/mcp/p02.rt (796), rt/src/mcp/p03.rt (807), rt/src/mcp/p04.rt (844), rt/src/mcp/p05.rt (825), rt/src/mcp/p06.rt (382) | 16 | 506 |
| lib/mcp_remote.ml | 3321 | rt/src/mcp_remote.rt (16), rt/src/mcp_remote/p01.rt (798), rt/src/mcp_remote/p02.rt (789), rt/src/mcp_remote/p03.rt (805), rt/src/mcp_remote/p04.rt (819), rt/src/mcp_remote/p05.rt (896), rt/src/mcp_remote/p06.rt (695) | 12 | 10 |
| lib/npm_config.ml | 83 | rt/src/npm_config.rt (109) | 0 | 1 |
| lib/oauth_refresh.ml | 334 | rt/src/oauth_refresh.rt (593) | 3 | 3 |
| lib/prompt_attach.ml | 3580 | rt/src/prompt_attach.rt (18), rt/src/prompt_attach/p01.rt (599), rt/src/prompt_attach/p02.rt (534), rt/src/prompt_attach/p03.rt (403), rt/src/prompt_attach/p04.rt (334), rt/src/prompt_attach/p05.rt (541), rt/src/prompt_attach/p06.rt (444), rt/src/prompt_attach/p07.rt (553), rt/src/prompt_attach/p08.rt (633) | 0 | 3 |
| lib/provider_bedrock.ml | 2634 | rt/src/provider_bedrock.rt (11), rt/src/provider_bedrock/p01.rt (501), rt/src/provider_bedrock/p02.rt (857), rt/src/provider_bedrock/p03.rt (470), rt/src/provider_bedrock/p04.rt (310), rt/src/provider_bedrock/p05.rt (298) | 0 | 3 |
| lib/provider_error.ml | 835 | rt/src/provider_error.rt (869) | 0 | 81 |
| lib/provider_gateway.ml | 14 | rt/src/provider_gateway.rt (22) | 0 | 0 |
| lib/provider_gemini.ml | 1117 | rt/src/provider_gemini.rt (6), rt/src/provider_gemini/p01.rt (991), rt/src/provider_gemini/p02.rt (500) | 0 | 0 |
| lib/pty_info.ml | 57 | rt/src/pty_info.rt (80) | 0 | 1 |
| lib/pty_socket.ml | 605 | rt/src/pty_socket.rt (909) | 0 | 3 |
| lib/save_limit.ml | 61 | rt/src/save_limit.rt (72) | 0 | 1 |
| lib/session_blob.ml | 248 | rt/src/session_blob.rt (270) | 4 | 44 |
| lib/session_runner.ml | 1065 | rt/src/session_runner.rt (12), rt/src/session_runner/p01.rt (439), rt/src/session_runner/p02.rt (498), rt/src/session_runner/p03.rt (363), rt/src/session_runner/p04.rt (292) | 0 | 6 |
| lib/shutdown_deadline.ml | 146 | rt/src/shutdown_deadline.rt (282) | 2 | 3 |
| lib/simulated_provider.ml | 966 | rt/src/simulated_provider.rt (8), rt/src/simulated_provider/p01.rt (581), rt/src/simulated_provider/p02.rt (580), rt/src/simulated_provider/p03.rt (255) | 0 | 5 |
| lib/skill_discovery.ml | 371 | rt/src/skill_discovery.rt (510) | 4 | 1 |
| lib/tool_hooks.ml | 2202 | rt/src/tool_hooks.rt (17), rt/src/tool_hooks/p01.rt (918), rt/src/tool_hooks/p02.rt (626), rt/src/tool_hooks/p03.rt (664), rt/src/tool_hooks/p04.rt (393), rt/src/tool_hooks/p05.rt (813) | 2 | 0 |
| lib/tool_media.ml | 519 | rt/src/tool_media.rt (648) | 0 | 0 |
| lib/tool_model_policy.ml | 40 | rt/src/tool_model_policy.rt (83) | 0 | 1 |
| lib/tui_attention_sounds.ml | 414 | rt/src/tui_attention_sounds.rt (423) | 0 | 0 |
| lib/tui_data.ml | 2529 | rt/src/tui_data.rt (9), rt/src/tui_data/p01.rt (523), rt/src/tui_data/p02.rt (694), rt/src/tui_data/p03.rt (557), rt/src/tui_data/p04.rt (836) | 6 | 4 |
| lib/tui_dialogs.ml | 1328 | rt/src/tui_dialogs.rt (5), rt/src/tui_dialogs/p01.rt (842), rt/src/tui_dialogs/p02.rt (859) | 0 | 1 |
| lib/tui_plugin_js.ml | 1590 | rt/src/tui_plugin_js.rt (6), rt/src/tui_plugin_js/p01.rt (788), rt/src/tui_plugin_js/p02.rt (821) | 11 | 153 |
| lib/tui_wiring.ml | 9688 | rt/src/tui_wiring.rt (29), rt/src/tui_wiring/p01.rt (879), rt/src/tui_wiring/p02.rt (813), rt/src/tui_wiring/p03.rt (867), rt/src/tui_wiring/p04.rt (798), rt/src/tui_wiring/p05.rt (707), rt/src/tui_wiring/p06.rt (707), rt/src/tui_wiring/p07.rt (769), rt/src/tui_wiring/p08.rt (708), rt/src/tui_wiring/p09.rt (708), rt/src/tui_wiring/p10.rt (710), rt/src/tui_wiring/p11.rt (707), rt/src/tui_wiring/p12.rt (708), rt/src/tui_wiring/p13.rt (707), rt/src/tui_wiring/p14.rt (641) | 3 | 842 |
| lib/web_bundle.ml | 1888 | rt/src/web_bundle.rt (10), rt/src/web_bundle/p01.rt (738), rt/src/web_bundle/p02.rt (552), rt/src/web_bundle/p03.rt (649) | 0 | 0 |

Totals: 43/43 sources, 62,220 source lines, 137 target files, 73,720 target lines, 70 RT-STUB markers, 1,736 RT-TODO markers. Remaining source files: none. No compile/run/proof performed; no git commit/push by shard.
