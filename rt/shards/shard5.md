# shard5 coverage (copy phase, no compile/run/proof)

Baseline ococ 0.1.249 4ebe0aa3, branch ococrt. Assignment: 42 source files, 62211 source lines.
Status: copy complete for all 42 assigned files. No compile, no run, no proof, no -O3 performed.
Totals: 128 target .rt files, 71042 target lines, every .rt <1000 lines (max 940, catalog_marshal/p01.rt).
Marker counts below are literal RT-STUB / RT-TODO occurrences on disk: 197 / 1758.

| source | source lines | targets (lines) | RT-STUB markers | RT-TODO markers |
|---|---:|---|---:|---:|
| lib/ai_speech.ml | 399 | rt/src/ai_speech.rt (429) | 0 | 4 |
| lib/artifact_provider.ml | 518 | rt/src/artifact_provider.rt (677) | 0 | 2 |
| lib/auth_login.ml | 2428 | rt/src/auth_login.rt (10), rt/src/auth_login/p01.rt (719), rt/src/auth_login/p02.rt (597), rt/src/auth_login/p03.rt (628), rt/src/auth_login/p04.rt (476) | 0 | 22 |
| lib/browser_egress.ml | 1066 | rt/src/browser_egress.rt (23), rt/src/browser_egress/p01.rt (856), rt/src/browser_egress/p02.rt (437) | 0 | 94 |
| lib/catalog_marshal.ml | 11985 | rt/src/catalog_marshal.rt (32), rt/src/catalog_marshal/p01.rt (940), rt/src/catalog_marshal/p02.rt (904), rt/src/catalog_marshal/p03.rt (904), rt/src/catalog_marshal/p04.rt (904), rt/src/catalog_marshal/p05.rt (904), rt/src/catalog_marshal/p06.rt (904), rt/src/catalog_marshal/p07.rt (904), rt/src/catalog_marshal/p08.rt (904), rt/src/catalog_marshal/p09.rt (904), rt/src/catalog_marshal/p10.rt (904), rt/src/catalog_marshal/p11.rt (904), rt/src/catalog_marshal/p12.rt (904), rt/src/catalog_marshal/p13.rt (904), rt/src/catalog_marshal/p14.rt (346) | 4 | 0 |
| lib/connect.ml | 3136 | rt/src/connect.rt (17), rt/src/connect/p01.rt (755), rt/src/connect/p02.rt (739), rt/src/connect/p03.rt (704), rt/src/connect/p04.rt (737), rt/src/connect/p05.rt (830), rt/src/connect/p06.rt (370) | 0 | 79 |
| lib/context_usage.ml | 152 | rt/src/context_usage.rt (183) | 0 | 3 |
| lib/file_access.ml | 318 | rt/src/file_access.rt (499) | 0 | 10 |
| lib/frontend_plugin.ml | 272 | rt/src/frontend_plugin.rt (316) | 0 | 27 |
| lib/fuzzy_accents.ml | 617 | rt/src/fuzzy_accents.rt (618) | 0 | 0 |
| lib/goal_wire.ml | 454 | rt/src/goal_wire.rt (722) | 5 | 34 |
| lib/js_subset.ml | 680 | rt/src/js_subset.rt (836) | 0 | 69 |
| lib/json.ml | 857 | rt/src/json.rt (10), rt/src/json/p01.rt (565), rt/src/json/p02.rt (704) | 5 | 35 |
| lib/location.ml | 47 | rt/src/location.rt (52) | 0 | 1 |
| lib/location_watcher_policy.ml | 58 | rt/src/location_watcher_policy.rt (69) | 0 | 0 |
| lib/machine.ml | 777 | rt/src/machine.rt (615) | 9 | 59 |
| lib/machine_link.ml | 5726 | rt/src/machine_link.rt (107), rt/src/machine_link/mux.rt (12), rt/src/machine_link/mux/p01.rt (867), rt/src/machine_link/mux/p02.rt (564), rt/src/machine_link/p01.rt (604), rt/src/machine_link/p02.rt (733), rt/src/machine_link/p03.rt (843), rt/src/machine_link/p04.rt (857), rt/src/machine_link/p05.rt (844) | 67 | 469 |
| lib/mcp_skill.ml | 421 | rt/src/mcp_skill.rt (287) | 0 | 35 |
| lib/media_lowering.ml | 1443 | rt/src/media_lowering.rt (14), rt/src/media_lowering/p01.rt (724), rt/src/media_lowering/p02.rt (167), rt/src/media_lowering/p03.rt (749), rt/src/media_lowering/p04.rt (382) | 5 | 74 |
| lib/migrations.ml | 2186 | rt/src/migrations.rt (23), rt/src/migrations/p01.rt (814), rt/src/migrations/p02.rt (830), rt/src/migrations/p03.rt (728) | 0 | 83 |
| lib/provider3_wire.ml | 541 | rt/src/provider3_wire.rt (568) | 0 | 12 |
| lib/provider_media.ml | 3567 | rt/src/provider_media.rt (13), rt/src/provider_media/p01.rt (798), rt/src/provider_media/p02.rt (696), rt/src/provider_media/p03.rt (644), rt/src/provider_media/p04.rt (858), rt/src/provider_media/p05.rt (814), rt/src/provider_media/p06.rt (782) | 0 | 2 |
| lib/provider_meta.ml | 735 | rt/src/provider_meta.rt (866) | 0 | 9 |
| lib/provider_openai.ml | 2581 | rt/src/provider_openai.rt (8), rt/src/provider_openai/p01.rt (929), rt/src/provider_openai/p02.rt (881), rt/src/provider_openai/p03.rt (815) | 0 | 30 |
| lib/provider_options_v1.ml | 72 | rt/src/provider_options_v1.rt (106) | 0 | 0 |
| lib/reference.ml | 230 | rt/src/reference.rt (456) | 5 | 17 |
| lib/repository.ml | 343 | rt/src/repository.rt (449) | 0 | 1 |
| lib/responses_ws.ml | 1147 | rt/src/responses_ws.rt (6), rt/src/responses_ws/p01.rt (627), rt/src/responses_ws/p02.rt (597) | 13 | 22 |
| lib/session_execution.ml | 127 | rt/src/session_execution.rt (176) | 0 | 0 |
| lib/session_mention.ml | 252 | rt/src/session_mention.rt (349) | 0 | 6 |
| lib/session_usage.ml | 185 | rt/src/session_usage.rt (236) | 0 | 12 |
| lib/shared_cache.ml | 198 | rt/src/shared_cache.rt (245) | 10 | 17 |
| lib/skill_builtins.ml | 1964 | rt/src/skill_builtins.rt (7), rt/src/skill_builtins/p01.rt (803), rt/src/skill_builtins/p02.rt (829), rt/src/skill_builtins/p03.rt (334) | 0 | 0 |
| lib/snapshot.ml | 909 | rt/src/snapshot.rt (5), rt/src/snapshot/p01.rt (642), rt/src/snapshot/p02.rt (636) | 0 | 7 |
| lib/sqlite_store.ml | 4059 | rt/src/sqlite_store.rt (22), rt/src/sqlite_store/p01.rt (663), rt/src/sqlite_store/p02.rt (725), rt/src/sqlite_store/p03.rt (723), rt/src/sqlite_store/p04.rt (720), rt/src/sqlite_store/p05.rt (725), rt/src/sqlite_store/p06.rt (719), rt/src/sqlite_store/p07.rt (682), rt/src/sqlite_store/p08.rt (81) | 36 | 192 |
| lib/token_price.ml | 1039 | rt/src/token_price.rt (35), rt/src/token_price/p01.rt (775), rt/src/token_price/p02.rt (670) | 2 | 30 |
| lib/tool_patch.ml | 1270 | rt/src/tool_patch.rt (12), rt/src/tool_patch/p01.rt (821), rt/src/tool_patch/p02.rt (733) | 1 | 20 |
| lib/tool_read.ml | 1719 | rt/src/tool_read.rt (7), rt/src/tool_read/p01.rt (768), rt/src/tool_read/p02.rt (670), rt/src/tool_read/p03.rt (879) | 0 | 3 |
| lib/tool_wire.ml | 33 | rt/src/tool_wire.rt (192) | 2 | 0 |
| lib/tui_pixel.ml | 4775 | rt/src/tui_pixel.rt (22), rt/src/tui_pixel/p01.rt (855), rt/src/tui_pixel/p02.rt (850), rt/src/tui_pixel/p03.rt (856), rt/src/tui_pixel/p04.rt (839), rt/src/tui_pixel/p05.rt (424), rt/src/tui_pixel/p06.rt (844), rt/src/tui_pixel/p07.rt (475) | 13 | 27 |
| lib/verbosity.ml | 101 | rt/src/verbosity.rt (147) | 0 | 0 |
| sqrequest/sqrequest.ml | 2824 | rt/sqrequest/sqrequest.rt (32), rt/sqrequest/sqrequest/p01.rt (861), rt/sqrequest/sqrequest/p02.rt (785), rt/sqrequest/sqrequest/p03.rt (836), rt/sqrequest/sqrequest/p04.rt (851), rt/sqrequest/sqrequest/p05.rt (60) | 20 | 251 |

## Stub/TODO classes (compile/fix loop owes these)
- RT-STUB loud panics: Marshal.from_string + Digest MD5 (catalog_marshal, media_lowering); Unix socket/fd/process/signal surface (machine_link, sqlite_store, responses_ws, sqrequest incl. Gc control + sq_* externs); Notty.I/Notty.A image/attr (tui_pixel); Obj erasure (shared_cache); Unix.localtime (machine, token_price, tool_wire); shared rt_* shim helpers (json/goal_wire/reference/media_lowering/sqlite_store).
- RT-TODO main classes: unannotated param/return types (RtTodo/ArgN/_ placeholders), labelled/optional arg conventions, exception->Result propagation (raise currently panic!/match approximations), try/with arms, cons/pipe/concat operators, record-constructor names, module-level mutable/lazy statics, Mutex/Condvar guard scope, stdlib call rewrites, ownership/clone points.
- Data fidelity checks reported by groups: catalog_marshal payload chunks verbatim (concat SHA-256 identical), sqlite/migrations SQL + string literals verbatim, skill_builtins embedded text verbatim, fuzzy_accents 611/611 entries, tool_wire constructor counts match.
- Layout notes: machine_link nested Mux split under rt/src/machine_link/mux/ (index+p01/p02) to stay <1000 lines; catalog_marshal payload list split as payload_chunks_NN arrays across p01-p14 with payload_base64() concatenating in order; migrations oversized all list split all_part1..3 with all() concatenating.
- Remaining in copy scope: none. All 42/42 assigned sources have targets on disk.
