# shard1 coverage

Baseline ococ 0.1.249 (4ebe0aa3). Copy phase: no compile/run/proof/-O3,
no binary-size work, no commit/push by shard. Method (honest):
identity/provider_alibaba/tool_grep/bear_chacha/model_ref and
sq_tls/jsonc_edit/server9/plugin_ocaml by copy workers (manual);
the rest script-assisted mechanical copy (declarations/types/operators/
match/if/let-in converted, names/strings/comments preserved,
types/application syntax marked RT-TODO for compile loop) after
6 of 8 copy workers died on inference 429. handoff_signal and
bear_mlkem.mli interface hand-written, then overwritten by the
bear_mlkem.ml implementation shard (same target name; interface
covered by implementation, 460 lines). Giant functions (>900 lines)
split into continuation chunk fns marked RT-TODO.

| source | source lines | target files | target lines | max file | RT-TODO | RT-STUB |
|---|---:|---:|---:|---:|---:|---:|
| lib/ai_freeform.ml | 562 | 1 | 641 | 641 | 25 | 0 |
| lib/ai_media_jobs.ml | 2190 | 4 | 2333 | 922 | 51 | 0 |
| lib/background_jobs.ml | 516 | 1 | 614 | 614 | 44 | 0 |
| lib/cli.ml | 36011 | 46 | 37456 | 944 | 511 | 5 |
| lib/config_observers.ml | 310 | 1 | 392 | 392 | 22 | 0 |
| lib/config_wire.ml | 124 | 1 | 134 | 134 | 4 | 0 |
| lib/editor_context.ml | 269 | 1 | 328 | 328 | 16 | 0 |
| lib/effort_updates.ml | 734 | 1 | 790 | 790 | 26 | 0 |
| lib/handoff_signal.ml | 33 | 1 | 49 | 49 | 1 | 0 |
| lib/hashcons_obj.ml | 94 | 1 | 106 | 106 | 3 | 0 |
| lib/host_metrics.ml | 356 | 1 | 405 | 405 | 20 | 2 |
| lib/identity.ml | 1278 | 5 | 1928 | 592 | 5 | 0 |
| lib/jsonc_edit.ml | 780 | 1 | 724 | 724 | 1 | 0 |
| lib/model_ref.ml | 72 | 1 | 102 | 102 | 0 | 0 |
| lib/plugin.ml | 1446 | 3 | 1660 | 939 | 63 | 0 |
| lib/plugin_js.ml | 864 | 2 | 931 | 928 | 29 | 0 |
| lib/plugin_ocaml.ml | 157 | 1 | 226 | 226 | 1 | 0 |
| lib/plugin_wiring.ml | 2622 | 5 | 2858 | 943 | 76 | 0 |
| lib/provider_alibaba.ml | 1040 | 4 | 1655 | 667 | 10 | 0 |
| lib/provider_plugins.ml | 1152 | 3 | 1247 | 874 | 35 | 0 |
| lib/provider_zai_venice.ml | 1081 | 3 | 1252 | 938 | 30 | 0 |
| lib/schema_contracts.ml | 655 | 1 | 779 | 779 | 40 | 0 |
| lib/server9.ml | 393 | 1 | 509 | 509 | 1 | 0 |
| lib/service.ml | 2439 | 4 | 2633 | 931 | 65 | 0 |
| lib/session_asset.ml | 950 | 3 | 1012 | 685 | 19 | 0 |
| lib/session_diff.ml | 201 | 1 | 208 | 208 | 2 | 0 |
| lib/session_view.ml | 182 | 1 | 219 | 219 | 15 | 0 |
| lib/tool_glob.ml | 449 | 1 | 513 | 513 | 22 | 0 |
| lib/tool_grep.ml | 627 | 1 | 792 | 792 | 1 | 0 |
| lib/tui_graphics.ml | 228 | 1 | 262 | 262 | 8 | 0 |
| lib/wellknown.ml | 423 | 1 | 497 | 497 | 25 | 0 |
| lib/worktree.ml | 1632 | 4 | 1917 | 944 | 81 | 0 |
| sqrequest/bear_chacha.ml | 256 | 1 | 287 | 287 | 0 | 0 |
| sqrequest/bear_mlkem.mli | 48 | 1 | 460 | 460 | 89 | 0 |
| sqrequest/sq_platform.ml | 60 | 1 | 79 | 79 | 4 | 0 |
| sqrequest/sq_tls.ml | 1975 | 6 | 2918 | 785 | 2 | 10 |

Totals: 36/36 source files, 62209 source lines, 115 target .rt files, 68916 target lines, RT-TODO 1347, RT-STUB 17.
Every target .rt < 1000 lines (max column above). Remaining: none.
RT-STUB sites: cli exceptions (5), host_metrics externs (2),
sq_tls externs/stubs (10).
