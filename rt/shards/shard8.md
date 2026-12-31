# shard8 coverage (copy phase, no compile/run/proof)

Baseline ococ 0.1.249 4ebe0aa3. Assigned 43 files.
Done 42/43; skipped 1: sqrequest/bear_chacha.mli.
Source lines covered 62204; target files 120; target lines 63000.
RT-STUB total 0 (no external declarations in shard8 sources); RT-TODO markers 2290 occurrences in target files (2116 counted during transliteration plus markers in preserved text; compile loop resolves).
Method: mechanical OCaml->Rattle transliteration preserving logic text, comments and strings,
syntax mapped per rt/CONTRACT.md; unhandled constructs marked RT-TODO at site, externs RT-STUB panic fns.

| source | src lines | targets (lines) | stubs | todos | note |
|---|---:|---|---:|---:|---|
| lib/ai_media_outcomes.ml | 257 | rt/src/ai_media_outcomes.rt (267) | 0 | 12 |  |
| lib/api_with.ml | 403 | rt/src/api_with.rt (415) | 0 | 20 |  |
| lib/codemode_exec.ml | 7330 | rt/src/codemode_exec.rt (21), rt/src/codemode_exec/p01.rt (749), rt/src/codemode_exec/p02.rt (705), rt/src/codemode_exec/p03.rt (716), rt/src/codemode_exec/p04.rt (717), rt/src/codemode_exec/p05.rt (806), rt/src/codemode_exec/p06.rt (702), rt/src/codemode_exec/p07.rt (829), rt/src/codemode_exec/p08.rt (706), rt/src/codemode_exec/p09.rt (923), rt/src/codemode_exec/p10.rt (528) | 0 | 261 |  |
| lib/codex_clean.ml | 65 | rt/src/codex_clean.rt (67) | 0 | 4 |  |
| lib/compaction.ml | 2287 | rt/src/compaction.rt (9), rt/src/compaction/p01.rt (704), rt/src/compaction/p02.rt (741), rt/src/compaction/p03.rt (834), rt/src/compaction/p04.rt (82) | 0 | 148 |  |
| lib/config_discovery.ml | 193 | rt/src/config_discovery.rt (206) | 0 | 32 |  |
| lib/config_model.ml | 52 | rt/src/config_model.rt (61) | 0 | 1 |  |
| lib/credential.ml | 439 | rt/src/credential.rt (474) | 0 | 20 |  |
| lib/credential_chain.ml | 855 | rt/src/credential_chain.rt (5), rt/src/credential_chain/p01.rt (781), rt/src/credential_chain/p02.rt (60) | 0 | 48 |  |
| lib/cxu_web.ml | 2511 | rt/src/cxu_web.rt (7), rt/src/cxu_web/p01.rt (950), rt/src/cxu_web/p02.rt (950), rt/src/cxu_web/p03.rt (613) | 0 | 0 |  |
| lib/cxu_web_api.ml | 2898 | rt/src/cxu_web_api.rt (9), rt/src/cxu_web_api/p01.rt (910), rt/src/cxu_web_api/p02.rt (950), rt/src/cxu_web_api/p03.rt (950), rt/src/cxu_web_api/p04.rt (85) | 0 | 51 |  |
| lib/form_present.ml | 1485 | rt/src/form_present.rt (7), rt/src/form_present/p01.rt (740), rt/src/form_present/p02.rt (708), rt/src/form_present/p03.rt (75) | 0 | 72 |  |
| lib/fs_search.ml | 319 | rt/src/fs_search.rt (307) | 0 | 21 |  |
| lib/identity_wire.ml | 235 | rt/src/identity_wire.rt (243) | 0 | 10 |  |
| lib/job_recovery.ml | 969 | rt/src/job_recovery.rt (5), rt/src/job_recovery/p01.rt (712), rt/src/job_recovery/p02.rt (307) | 0 | 33 |  |
| lib/logging.ml | 158 | rt/src/logging.rt (185) | 0 | 13 |  |
| lib/mcp_resilience.ml | 224 | rt/src/mcp_resilience.rt (254) | 0 | 9 |  |
| lib/message.ml | 586 | rt/src/message.rt (621) | 0 | 8 |  |
| lib/oauth_exec.ml | 4766 | rt/src/oauth_exec.rt (13), rt/src/oauth_exec/p01.rt (703), rt/src/oauth_exec/p02.rt (730), rt/src/oauth_exec/p03.rt (944), rt/src/oauth_exec/p04.rt (898), rt/src/oauth_exec/p05.rt (714), rt/src/oauth_exec/p06.rt (671) | 0 | 168 |  |
| lib/plugin_transform.ml | 1221 | rt/src/plugin_transform.rt (5), rt/src/plugin_transform/p01.rt (844), rt/src/plugin_transform/p02.rt (417) | 0 | 41 |  |
| lib/project_id.ml | 301 | rt/src/project_id.rt (299) | 0 | 19 |  |
| lib/prompt_guard.ml | 43 | rt/src/prompt_guard.rt (45) | 0 | 2 |  |
| lib/provider_anthropic.ml | 1933 | rt/src/provider_anthropic.rt (7), rt/src/provider_anthropic/p01.rt (712), rt/src/provider_anthropic/p02.rt (708), rt/src/provider_anthropic/p03.rt (490) | 0 | 93 |  |
| lib/provider_cohere.ml | 1093 | rt/src/provider_cohere.rt (5), rt/src/provider_cohere/p01.rt (720), rt/src/provider_cohere/p02.rt (441) | 0 | 65 |  |
| lib/push_crypto.ml | 149 | rt/src/push_crypto.rt (157) | 0 | 5 |  |
| lib/release.ml | 887 | rt/src/release.rt (3), rt/src/release/p01.rt (926) | 0 | 12 |  |
| lib/server_events.ml | 2711 | rt/src/server_events.rt (9), rt/src/server_events/p01.rt (716), rt/src/server_events/p02.rt (745), rt/src/server_events/p03.rt (708), rt/src/server_events/p04.rt (562) | 0 | 148 |  |
| lib/server_handlers.ml | 7444 | rt/src/server_handlers.rt (17), rt/src/server_handlers/p01.rt (950), rt/src/server_handlers/p02.rt (950), rt/src/server_handlers/p03.rt (950), rt/src/server_handlers/p04.rt (950), rt/src/server_handlers/p05.rt (950), rt/src/server_handlers/p06.rt (950), rt/src/server_handlers/p07.rt (950), rt/src/server_handlers/p08.rt (796) | 0 | 0 |  |
| lib/server_sse.ml | 641 | rt/src/server_sse.rt (682) | 0 | 31 |  |
| lib/session.ml | 538 | rt/src/session.rt (559) | 0 | 19 |  |
| lib/session_claim.ml | 393 | rt/src/session_claim.rt (410) | 0 | 49 |  |
| lib/session_deep.ml | 2051 | rt/src/session_deep.rt (7), rt/src/session_deep/p01.rt (703), rt/src/session_deep/p02.rt (710), rt/src/session_deep/p03.rt (685) | 0 | 95 |  |
| lib/session_search.ml | 1404 | rt/src/session_search.rt (5), rt/src/session_search/p01.rt (782), rt/src/session_search/p02.rt (644) | 0 | 55 |  |
| lib/shell_cleanup.ml | 101 | rt/src/shell_cleanup.rt (109) | 0 | 4 |  |
| lib/shell_registry.ml | 491 | rt/src/shell_registry.rt (504) | 0 | 24 |  |
| lib/tool_updates.ml | 91 | rt/src/tool_updates.rt (98) | 0 | 10 |  |
| lib/tui_attention.ml | 711 | rt/src/tui_attention.rt (725) | 0 | 48 |  |
| lib/tui_input.ml | 3566 | rt/src/tui_input.rt (11), rt/src/tui_input/p01.rt (732), rt/src/tui_input/p02.rt (701), rt/src/tui_input/p03.rt (720), rt/src/tui_input/p04.rt (701), rt/src/tui_input/p05.rt (673) | 0 | 193 |  |
| lib/tui_theme.ml | 751 | rt/src/tui_theme.rt (779) | 0 | 17 |  |
| lib/tui_util.ml | 3706 | rt/src/tui_util.rt (11), rt/src/tui_util/p01.rt (950), rt/src/tui_util/p02.rt (700), rt/src/tui_util/p03.rt (723), rt/src/tui_util/p04.rt (707), rt/src/tui_util/p05.rt (574) | 0 | 133 |  |
| lib/variant.ml | 1051 | rt/src/variant.rt (5), rt/src/variant/p01.rt (712), rt/src/variant/p02.rt (394) | 0 | 19 |  |
| sqrequest/bear_chacha.mli | 23 | - | 0 | 0 | SKIPPED: target rt/sqrequest/bear_chacha.rt is also shard1 target for sqrequest/bear_chacha.ml; interface vals aead_encrypt/aead_decrypt recorded here, file not touched to avoid overwriting shard1 |
| sqrequest/bear_tls_server.ml | 4895 | rt/sqrequest/bear_tls_server.rt (15), rt/sqrequest/bear_tls_server/p01.rt (704), rt/sqrequest/bear_tls_server/p02.rt (710), rt/sqrequest/bear_tls_server/p03.rt (950), rt/sqrequest/bear_tls_server/p04.rt (716), rt/sqrequest/bear_tls_server/p05.rt (950), rt/sqrequest/bear_tls_server/p06.rt (713), rt/sqrequest/bear_tls_server/p07.rt (175) | 0 | 103 |  |
