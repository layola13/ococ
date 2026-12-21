# AE11-S14-PRE inventory — 181 new modules vs mainline crates

Assignment: xiaomao relay 77395 (ack 77398), Muse 77382.
181 baseline `e5af76204ac321e545ba905b472d30f57ea6de2b`
(lion 77226 lock, release 0.1.181) vs mainline
`cat-sla-overwrite` `a807495d53b5fa19f0396c2db1e927b574ec5ca3`.

Method: `lib/*.ml` name diff between the two trees gives exactly
the 21 new modules (291 vs 270). Each was checked for a crate
`sla/crates/<module>/src/<module>.sla` in the a807495d tree
(274 crates) and for coverage mentions under `sla/` in that tree
(the few hits — `cn_claude_agent_name` in connect,
`psdk_tui_find_command` in plugin_sdk, `sh_session_context_usage`
in server_handlers, `S.shutdown_deadline_ms` in the service
oracle — are unrelated identifiers, not coverage).

## Result: covered 0 / uncovered 21 / thin-shell 0

All 21 are uncovered: no same-name crate, no covering crate.
Total 14,493 lib lines. Oracle row set: 116 rows + PASS,
`ae11_s14pre_oracle/expected.txt`, original modules double-run
byte-identical (see `ae11_s14pre_oracle/run_oracle.py`).
Harness skeleton: `ae11_s14pre.toml` + `ae11_s14pre_main.sla` +
`ae11_s14pre_link_smoke.py` (placeholder surfaces carrying the
expected oracle row count per module; whole+object native,
fn-size peak < 5000, heap SA_HEAP_BYTES=1900000000).
Real implementation waits for the 181 increment list to be
finalized; nothing here is an SLA port of these modules yet.

| module | lib lines | class | oracle rows | external deps (beyond stdlib) | oracle surfaces exercised |
|---|---|---|---|---|---|
| browser_connection | 1397 | uncovered | 4 | Json | constants, error constructors, base64 encode/decode, json_string_field |
| browser_rpc | 2192 | uncovered | 8 | Json, Message | constants, url_protocol/extension_origin/refusal, loopback_address, matches_url, tab/file/ref id validity, base64, schema builders, validate_against |
| browser_tools | 2296 | uncovered | 6 | Browser_connection, Browser_rpc, Global_paths, Json, Message, Permission, Provider_bedrock | string helpers, js_number, path resolve/contains/relative/basename/dirname/extname, field get/set/remove, Message.json roundtrip, authorize_files, percent_decode |
| claude_agent | 2029 | uncovered | 9 | Claude_agent_proc, Global_paths, Json, Media_lowering, Message, Models_catalog, Provider_bedrock, Provider_plugins, Turn | record_key, record JSON roundtrip, canonical hash_json, groups, decide (fresh), model_name, version_at_least/version_error, replace_all |
| claude_agent_proc | 428 | uncovered | 6 | Json, Provider_plugins | home_of, config_dirs, connection_env, argv (session + resume), initialize_request |
| codex_clean | 65 | uncovered | 3 | Global_paths | targets, backup_path, run on empty fixture |
| context_usage | 128 | uncovered | 6 | Message, Models_catalog, Tui_util | of_messages (none/basic/cache/cold-start/boundary-missing), cost_tiers_price_cache |
| frontend_plugin | 270 | uncovered | 2 | Json | strings/string/int field extraction, spawn missing path |
| gc_policy | 381 | uncovered | 4 | Tui_message (comment only) | parse_mb, budget/tier under OPENCODE_MEM=64, by_tier, idle/compact/growth/slack derived values |
| hashcons_obj | 94 | uncovered | 4 | — | share equality + physical sharing, sharer string merge, share int |
| html_entities | 2145 | uncovered | 2 | — | lookup (named + missing), table size 2125 |
| job_recovery | 585 | uncovered | 8 | Background_jobs, Json, Message, Sqlite_store, Video_generation | status codec, recovery JSON roundtrip, finished/failed/cancelled outputs, body/state of record, notice_text, upsert_sql, pending (memory) |
| memdiag | 170 | uncovered | 2 | — | words_mb, on_dumper |
| port_owner | 248 | uncovered | 8 | — | listeners (lsof), windows_listeners (netstat), reserved_range, matches, remedy linux/windows, managed_message (+range) |
| prompt_guard | 43 | uncovered | 5 | Json | validate same/system-changed/tool-changed/missing, error_message |
| proxy_flag | 1083 | uncovered | 11 | Global_paths, Json, Pty | validate_explicit, extract (url/bare/eq/empty), outbound_of_node (vless/trojan/json/bad, fake values), config_of_outbound, percent_decode |
| session_claim | 186 | uncovered | 2 | Global_paths | sanitize, owned_by_self (unclaimed) |
| shutdown_deadline | 127 | uncovered | 5 | Service | constants, format_duration, report empty/pending, signal_name |
| startup_target | 58 | uncovered | 6 | — | resolve (existing/missing/home/continued/continue-home-unsent), should_continue/initially_resolving |
| tui_find | 155 | uncovered | 7 | Message | parts_of_messages, pattern (+empty), ranges, matches, counts, same_match |
| tui_program_status | 413 | uncovered | 8 | Provider_bedrock | clip, record_id (valid + hashed), encode blocked, root idle/multi-blocked, reports, local_sessions, mini_pending |

## Oracle construction disclosure

- Original modules extracted verbatim from git at e5af7620 by
  `run_oracle.py`; real `json.ml` and `global_paths.ml` too.
- Dependency stubs in `ae11_s14pre_oracle/stubs/` carry the real
  type shapes from e5af7620; verbatim extracts where the surface
  is pure (Provider_bedrock sha256, Provider_plugins.Claude_agent,
  Tui_util.cache_hit_percent, Service constants,
  Video_generation.video_path, Sqlite_store sql literals,
  Permission leaf with no authorizer). Inert where the real
  module has side effects the rows must not depend on:
  Sqlite_store exec/query always Error (job_recovery rows use
  memory paths), Media_lowering.attachments_of_files = [],
  Models_catalog.claude_context_caps = identity,
  Background_jobs register/settle in-memory, Pty.unsetenv no-op,
  gc_policy malloc externals inert C stubs.
- Fixed env for determinism: HOME/XDG under /home/oracle,
  OPENCODE_MEM=64 (gc_policy tier rows). No clock/network rows;
  codex_clean timestamp and claude_agent_proc uuid are not
  exercised. Fake credential-shaped values only (proxy node
  uuid/password, ANTHROPIC_API_KEY=fake-key).
- Compile: ocamlopt -thread, OCaml 4.14.1. One pre-existing
  warning in job_recovery (Background_jobs.settle result
  discarded, same in the real tree).
