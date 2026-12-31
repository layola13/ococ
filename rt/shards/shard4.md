# shard 4 coverage (copy phase, no compile/run/proof)

Baseline ococ 0.1.249 (4ebe0aa3), branch ococrt. Assignment: 42 source
files, 62,222 lines (rt/MAP.tsv shard=4). Status: copy complete for all
42 sources. Targets: 132 .rt files, 72,192 lines, every file <1000
lines, every file starts with the Ported-from header (verified by
script over the shard's targets only). Marker occurrences in targets:
RT-TODO 1,326, RT-STUB 330 (occurrences, incl. header TODOs and stub
call sites; distinct stub definitions are fewer, listed below).
No compile, no run, no proof, no -O3 was performed in this phase.
Method: 6 parallel groups by line balance (server_gap alone, others
~9.5k lines), script-assisted OCaml->Rattle translation with samples
inspected per file, some small files hand-translated (tui_find,
memdiag, upstream_session, fs_util/tui_slot signatures). One group
initially failed (rate limit) and was redone by the shard lead with
the same transpiler approach; its parse-error cascades were fixed in
the transpiler (char-pattern '#', mutual-recursion `and` decls,
labelled params/types, notty operators) until top-level declaration
coverage was complete for shell_analysis/tui_notty/system_prompt.

| source | src lines | targets (lines) | RT-TODO occ | RT-STUB occ |
|---|---|---|---|---|
| lib/ai_loop.ml | 826 | rt/src/ai_loop.rt (797) | 13 | 0 |
| lib/app.ml | 16 | rt/src/app.rt (24) | 0 | 0 |
| lib/auth_models.ml | 438 | rt/src/auth_models.rt (451) | 2 | 0 |
| lib/catalog_fetch.ml | 1254 | rt/src/catalog_fetch.rt (5), rt/src/catalog_fetch/p01.rt (928), rt/src/catalog_fetch/p02.rt (670) | 35 | 52 |
| lib/cli_wire.ml | 1299 | rt/src/cli_wire.rt (5), rt/src/cli_wire/p01.rt (940), rt/src/cli_wire/p02.rt (293) | 41 | 16 |
| lib/config.ml | 1083 | rt/src/config.rt (6), rt/src/config/p01.rt (733), rt/src/config/p02.rt (874) | 0 | 0 |
| lib/config_load.ml | 5001 | rt/src/config_load.rt (24), rt/src/config_load/p01.rt (461), rt/src/config_load/p02.rt (722), rt/src/config_load/p03.rt (716), rt/src/config_load/p04.rt (712), rt/src/config_load/p05.rt (718), rt/src/config_load/p06.rt (719), rt/src/config_load/p07.rt (438), rt/src/config_load/p08.rt (692) | 18 | 18 |
| lib/editor_transport.ml | 1017 | rt/src/editor_transport.rt (10), rt/src/editor_transport/p01.rt (804), rt/src/editor_transport/p02.rt (385) | 80 | 44 |
| lib/error_summary.ml | 75 | rt/src/error_summary.rt (90) | 3 | 0 |
| lib/form_elicitation.ml | 540 | rt/src/form_elicitation.rt (537) | 5 | 0 |
| lib/formatter.ml | 748 | rt/src/formatter.rt (768) | 2 | 0 |
| lib/fs_util.ml | 69 | rt/src/fs_util.rt (102) | 5 | 1 |
| lib/http_engine.ml | 724 | rt/src/http_engine.rt (918) | 9 | 38 |
| lib/i18n.ml | 288 | rt/src/i18n.rt (395) | 0 | 0 |
| lib/kv.ml | 191 | rt/src/kv.rt (256) | 2 | 0 |
| lib/machine_iroh.ml | 494 | rt/src/machine_iroh.rt (758) | 1 | 4 |
| lib/managed_policy.ml | 128 | rt/src/managed_policy.rt (183) | 0 | 0 |
| lib/memdiag.ml | 170 | rt/src/memdiag.rt (256) | 1 | 7 |
| lib/mini.ml | 3930 | rt/src/mini.rt (13), rt/src/mini/p01.rt (935), rt/src/mini/p02.rt (914), rt/src/mini/p03.rt (865), rt/src/mini/p04.rt (846), rt/src/mini/p05.rt (861), rt/src/mini/p06.rt (379) | 67 | 10 |
| lib/model_preference.ml | 331 | rt/src/model_preference.rt (409) | 7 | 0 |
| lib/network_guard.ml | 51 | rt/src/network_guard.rt (61) | 1 | 0 |
| lib/openapi.ml | 402 | rt/src/openapi.rt (484) | 61 | 25 |
| lib/provider_google_inter.ml | 1889 | rt/src/provider_google_inter.rt (13), rt/src/provider_google_inter/p01.rt (893), rt/src/provider_google_inter/p02.rt (883), rt/src/provider_google_inter/p03.rt (160) | 9 | 0 |
| lib/provider_transport.ml | 2127 | rt/src/provider_transport.rt (10), rt/src/provider_transport/p01.rt (928), rt/src/provider_transport/p02.rt (527), rt/src/provider_transport/p03.rt (644), rt/src/provider_transport/p04.rt (874) | 2 | 0 |
| lib/run_cmd.ml | 1608 | rt/src/run_cmd.rt (12), rt/src/run_cmd/p01.rt (802), rt/src/run_cmd/p02.rt (310), rt/src/run_cmd/p03.rt (582) | 142 | 8 |
| lib/runner_routing.ml | 4626 | rt/src/runner_routing.rt (18), rt/src/runner_routing/p01.rt (868), rt/src/runner_routing/p02.rt (637), rt/src/runner_routing/p03.rt (672), rt/src/runner_routing/p04.rt (769), rt/src/runner_routing/p05.rt (335), rt/src/runner_routing/p06.rt (589), rt/src/runner_routing/p07.rt (517), rt/src/runner_routing/p08.rt (784) | 1 | 0 |
| lib/server_auth.ml | 124 | rt/src/server_auth.rt (204) | 1 | 0 |
| lib/server_gap.ml | 14701 | rt/src/server_gap.rt (48), rt/src/server_gap/p01.rt (895), rt/src/server_gap/p02.rt (878), rt/src/server_gap/p03.rt (827), rt/src/server_gap/p04.rt (875), rt/src/server_gap/p05.rt (861), rt/src/server_gap/p06.rt (831), rt/src/server_gap/p07.rt (874), rt/src/server_gap/p08.rt (875), rt/src/server_gap/p09.rt (610), rt/src/server_gap/p10.rt (873), rt/src/server_gap/p11.rt (882), rt/src/server_gap/p12.rt (209), rt/src/server_gap/p13.rt (841), rt/src/server_gap/p14.rt (821), rt/src/server_gap/p15.rt (793), rt/src/server_gap/p16.rt (806), rt/src/server_gap/p17.rt (853), rt/src/server_gap/p18.rt (859), rt/src/server_gap/p19.rt (148), rt/src/server_gap/p20.rt (941), rt/src/server_gap/p21.rt (618) | 164 | 26 |
| lib/session_cmd.ml | 1043 | rt/src/session_cmd.rt (12), rt/src/session_cmd/p01.rt (808), rt/src/session_cmd/p02.rt (143) | 5 | 5 |
| lib/shell_analysis.ml | 3516 | rt/src/shell_analysis.rt (17), rt/src/shell_analysis/p01.rt (244), rt/src/shell_analysis/p02.rt (853), rt/src/shell_analysis/p03.rt (916), rt/src/shell_analysis/p04.rt (703), rt/src/shell_analysis/p05.rt (853), rt/src/shell_analysis/p06.rt (908), rt/src/shell_analysis/p07.rt (826), rt/src/shell_analysis/p08.rt (293) | 55 | 0 |
| lib/system_prompt.ml | 876 | rt/src/system_prompt.rt (3), rt/src/system_prompt/p01.rt (871) | 4 | 2 |
| lib/tool_namespace_wire.ml | 2850 | rt/src/tool_namespace_wire.rt (14), rt/src/tool_namespace_wire/p01.rt (770), rt/src/tool_namespace_wire/p02.rt (798), rt/src/tool_namespace_wire/p03.rt (800), rt/src/tool_namespace_wire/p04.rt (341) | 164 | 22 |
| lib/tool_schema_projection.ml | 392 | rt/src/tool_schema_projection.rt (523) | 1 | 0 |
| lib/tool_web.ml | 2644 | rt/src/tool_web.rt (20), rt/src/tool_web/p01.rt (658), rt/src/tool_web/webfetch/p02.rt (696), rt/src/tool_web/webfetch/p03.rt (897), rt/src/tool_web/webfetch/p04.rt (232), rt/src/tool_web/websearch/p05.rt (217) | 183 | 6 |
| lib/tui_find.ml | 258 | rt/src/tui_find.rt (369) | 1 | 0 |
| lib/tui_keybind.ml | 573 | rt/src/tui_keybind.rt (386) | 14 | 0 |
| lib/tui_notty.ml | 2568 | rt/src/tui_notty.rt (11), rt/src/tui_notty/p01.rt (934), rt/src/tui_notty/p02.rt (908), rt/src/tui_notty/p03.rt (877), rt/src/tui_notty/p04.rt (790), rt/src/tui_notty/p05.rt (191) | 109 | 28 |
| lib/tui_slot.ml | 220 | rt/src/tui_slot.rt (294) | 19 | 1 |
| lib/tui_themes.ml | 2208 | rt/src/tui_themes.rt (9), rt/src/tui_themes/p01.rt (861), rt/src/tui_themes/p02.rt (711), rt/src/tui_themes/p03.rt (935), rt/src/tui_themes/p04.rt (33) | 45 | 2 |
| lib/upstream_session.ml | 45 | rt/src/upstream_session.rt (71) | 1 | 0 |
| lib/usage_limits.ml | 639 | rt/src/usage_limits.rt (613) | 38 | 1 |
| sqrequest/sq_dns.ml | 240 | rt/sqrequest/sq_dns.rt (377) | 15 | 14 |

## RT-STUB definitions (loud panic bodies, by source)

- server_gap (12 defs, 39 call sites): Unix.openfile, Unix.pipe,
  Unix.read, Unix.write_substring, Unix.close, Unix.fchmod,
  Unix.access, Unix.shutdown, Unix.waitpid, Gc.quick_stat,
  Gc.heap_words, Gc.live_words. Other Unix/Sys/Thread/Condition/
  Filename/Buffer/Bytes/String/List/Option/Hashtbl have real std
  helpers in p01; gmtime/localtime/mktime are UTC civil-calendar
  algorithms, timezone marked RT-TODO in p01.
- config_load (10): unix_close, unix_error_message, unix_openfile,
  unix_read, unix_EACCES, unix_ENOENT, unix_ENOTDIR, unix_EPERM,
  unix_O_RDONLY, unix_Unix_error (flag/error const values unpinned).
- provider_google_inter, auth_models, tui_find: none.
- session_cmd (1): unix_localtime.
- http_engine (23): filename_temp_file, obj_magic, sys_set_signal,
  sys_sigpipe, sys_Signal_ignore, unix_close, unix_error_message,
  unix_fstat, unix_lseek, unix_openfile, unix_pipe, unix_read,
  unix_set_close_on_exec, unix_unlink, unix_waitpid,
  unix_write_substring, unix_EAGAIN, unix_EINTR, unix_O_CLOEXEC,
  unix_O_RDWR, unix_SEEK_SET, unix_WNOHANG, unix_Unix_error.
- memdiag: Gc.Memprof.start, Gc.quick_stat, Gc.stat,
  Printexc.raw_backtrace/backtrace_slots/Slot.location.
- machine_iroh (3): libc_read, libc_write, libc_close (raw fd).
- mini (5): Unix.close, Unix.isatty, Unix.openfile, Unix.read,
  Unix.write. tui_themes (1): Unix.lstat.
- catalog_fetch (26): Digest.string, Digest.to_hex,
  Marshal.from_channel, Marshal.to_channel, Mutex.create/lock/unlock,
  Obj.field/is_block/is_int/obj/repr/size/tag, Scanf.sscanf,
  Thread.create/delay, Unix.close/error_message/gmtime/
  in_channel_of_descr/openfile/out_channel_of_descr/pipe/waitpid/write.
- tool_namespace_wire (10): close_in, close_out, in_channel_length,
  open_in_bin, open_out_bin, output_string, really_input_string,
  Unix.gmtime, Unix.localtime, Unix.mktime.
- tool_web (2): output_bytes, Unix.localtime.
- run_cmd (3): close_in, open_in_bin, really_input_string.
- editor_transport (21): Buffer.add_channel, close_in_noerr,
  in_channel_length, open_in_bin, Random.State.int, Random.State.make,
  really_input_string, Thread.create, Unix.close, Unix.connect,
  Unix.create_process, Unix.in_channel_of_descr,
  Unix.inet_addr_of_string, Unix.pipe, Unix.recv, Unix.send,
  Unix.shutdown, Unix.socket, Unix.stderr, Unix.stdin, Unix.waitpid.
- openapi (12): Buffer.add_channel, close_in_noerr, close_out,
  output_string, Thread.create, Thread.join, Unix.close,
  Unix.in_channel_of_descr, Unix.openfile, Unix.out_channel_of_descr,
  Unix.pipe, Unix.waitpid.
- shell_analysis: none. tui_notty (14): Condition.create/signal/wait,
  Mutex.create/lock/unlock, Thread.create, Unix.error_message,
  Unix.isatty, Unix.read, Unix.write, external console_setup,
  term_restore_install, term_restore_set_active.
- cli_wire (8): Digest.string, Digest.to_hex, Marshal.to_string,
  Sys.Signal_handle, Sys.set_signal, Thread.create, Thread.delay,
  Unix.alarm. system_prompt (1): Unix.localtime.
- sq_dns (7): Unix.close, Unix.getaddrinfo, Unix.inet_addr_of_string,
  Unix.recvfrom, Unix.sendto, Unix.setsockopt_float, Unix.socket.
- All other shard sources: no RT-STUB definitions.

## RT-TODO / compile-phase debt (honest, not hidden)

Marker occurrences per source are in the table. Category counts from
group reports exceed marker occurrences where placeholder types
(RtTodo/RtValue/RtRecord, `_` params) carry the debt without a marker
at every site. Main categories across the shard:

- Unannotated OCaml param/return types: `_`/omitted or RtTodo/RtValue
  placeholders (server_gap 391 RtValue sites; config_load param 203 +
  return 143; provider_google_inter 92+64; session_cmd 75+53;
  http_engine 61+37; auth_models 47+32; group-6 files 419
  `RT-TODO: param type` occurrences). Signatures are not real types yet.
- Labelled/optional args positionalised (optional params last or None
  padding on own-module calls); cross-module call sites may need
  reordering/None insertion; computed top-level values are fn() and
  need call-site `()`.
- Cons patterns as slice patterns with tail binding only in comment
  (shell_analysis 35, tui_notty 54, mini 28, tui_themes 18,
  provider_google_inter 23, tool_web 18, server_gap 43, others fewer):
  tail binding must be rewired in compile phase.
- Local recursive fns as inner fn items cannot capture (config_load
  122, tool_web 52, server_gap 39, session_cmd 20, http_engine 16,
  provider_google_inter 15, auth_models 21, others fewer).
- try/with arms match on Result<_,String> placeholder or catch_unwind
  with original arms in comment; exception identity collapsed;
  failwith/raise panic with verbatim message text pending Result
  conversion (server_gap exception-payload sites 31 listed in p01
  area markers with source lines).
- Record literals/patterns whose type lives in another module are
  anonymous or RtRecord placeholders (server_gap 27+5, mini 19+3,
  tool_namespace_wire 20, tui_themes 16, cli_wire 10+6, others fewer);
  constructor owning types assumed (crate::message::Ctor style) need
  Type::Variant qualification (session_cmd 149, provider_google_inter
  83 sites).
- config_load normalize_legacy is ~4,000 source lines: p02 holds its
  head and p03-p07 are include! fragments split at statement
  boundaries (not modules; index says so loudly) — deviation from
  pure declaration-boundary splitting out of necessity. server_gap
  pv_validate is a single declaration in p20 (941 lines). tool_web
  nested Webfetch/Websearch modules split under
  tool_web/webfetch|websearch/pNN.rt preserving crate paths;
  convert_html_to_markdown (~1010 source lines) compact-formatted.
- Cross-module signatures assumed from other shards' shapes
  (runner_provider, provider_*, stream, sqrequest, responses_ws,
  media_*, credential_chain, turn::Event, Json/Message variants,
  Tui_theme records, etc.) and will need reconciliation.
- Semantic deltas noted in code: managed_policy Filename.is_relative
  -> !Path::is_absolute() (empty path differs); provider_transport
  retry-after HTTP-date via days-from-civil, trace ids via xorshift,
  pool wake pipes -> Condvar; i18n read_file returns Result instead of
  raising; machine_iroh carrier String/from_utf8_lossy corrupts
  non-UTF8 frames; formatter spawn shapes (Termux/Windows) and
  stdout/stderr interleaving; provider_transport helper-thread write
  may complete after timeout, /dev/fd/N curl config inheritance;
  runner_routing module-init registration exposed as init() for crate
  root; string indexing is byte-index shaped; refs are Box::new/(*x),
  global refs Mutex cells; exact float formatting pending.
- Some runner_routing/formatter/tui_keybind lines were compressed by
  script to meet <1000; samples inspected, whole files not re-read
  after compression. A few source lines were redacted in tool output
  (secret/token-bearing) and inferred from context; no credential
  values invented.
- Disclosure: one group member mistakenly executed another shard's
  pre-existing /tmp cli copy script while probing it; it regenerated
  that shard's own cli targets deterministically. No other shard's
  targets were intentionally touched by shard 4.

## Remaining

None in copy scope: 42/42 sources have targets. Everything above is
compile/fix-loop debt, by design of the copy phase. No compile/run
claims are made.
