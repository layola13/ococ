#!/usr/bin/env python3
"""SA -> JS differential harness for komodo-generated .sa samples.

Pipeline under test (bear DM 67700): OCaml -> SA (komodo ocaml-sa
frontend) -> JS (Sunny, ocaml-sci emit_js). The .sa files here are
real frontend output, generated 2026-12-19 from the sibling .ml
with layola13/ocaml-sa main 3a2bd5c (`main.exe <file>.ml -o
<file>.sa`, DCE on). SA contract pin: ocaml-sci 54dc542.

Usage: SA_BIN=/path/to/ocaml-sci/main.exe python3 run_diff.py
       (or pass the binary as argv[1])

Per sample: `check`, interp `run`, `build-js` + node, each compared
byte-exact (stdout + exit code) against the stock-OCaml expected
output below. Exit 0 when every sample is PASS or matches a
recorded gap signature; anything else is FAIL (exit 1), so a
changed divergence is loud instead of silently absorbed.

Status (2026-12-20, connect unit): twenty-four
samples, JS 24/24 byte-exact. The new one is
ococ_connect (lib/connect.ml verbatim, 1290 lines,
closure 44465 source lines across 48 modules; .sa
341975 lines, frontend main ab65a43), driving
integration options/visible/members/choices/rows/
dialog, account management (accounts/sorted/adding/
select/rename/delete/toast/dialogs), method titles/
open actions, oauth attempt poll/code/copy/link
rows, form plan/validation/initial values, connected
toast and suggested logic, OpenCode Console server/
headers/device-code/poll/org/metadata/refresh
decisions, oauth forms and builtin integrations.
Expected from stock OCaml 4.14.1 (10200B), JS
byte-exact, interp records the sa_thr_tls_get gap.
Bear bit16+close landed (bear-ocaml-asm ef2fa32,
successor 8dcc689) after user release, but komodo
spawn pin gate still in flight and transform stays
disabled before G5-G7, so no spawn relink this unit.
Earlier (artifact_provider unit): twenty-three
samples, JS 23/23 byte-exact. The new one is
ococ_artifact_provider (lib/artifact_provider.ml verbatim,
518 lines, closure 44983 source lines across 49 modules;
.sa 271437 lines, frontend main ab65a43), driving the
provider registry (add/replace/remove/default/prompts/
create description), slugify, workspace_of credential
matrix, problem_of, console_send status matrix,
console_publish prepare/missing-blob upload/publish
(dedupe, replace, wakes_session, entry/title gates,
no-url/bad-json failures) and the console provider end
to end (destination, create slug+suffix+storage, update,
read inline/blob/skipped, delete) over scripted
transports. Expected from stock OCaml 4.14.1 (6728B),
JS byte-exact, interp records the sa_thr_tls_get gap.
Spawn bit16 pin still not landed (bear-ocaml-asm
cf62ab5), transform disabled awaiting user release, so
no spawn relink this unit. Earlier (catalog_fetch
unit): twenty-two samples, JS 22/22 byte-exact. The
new one is
ococ_catalog_fetch (lib/catalog_fetch.ml verbatim,
1020 lines, closure 41712 source lines across 38
modules; .sa 359088 lines, frontend main ab65a43),
driving event/default options, base64 encode/decode,
kv filename/keys, HTTP response parsing, bundled
JSON roundtrips, decode_bundled raw/compiled failure
paths, decoded-cache shape check, file-backed KV,
old-key eviction, load_from_cache gates, write_meta
memory path, refresh TTL skip, read_file_catalog,
bundled_snapshot gates/cache, consume_pending,
populate precedence (fetch disabled) and
get/invalidate/release_transient; gzip subprocess
paths not driven (fork wall). Expected from stock
OCaml 4.14.1 (2703B), JS byte-exact, interp records
the sa_thr_tls_get gap. Spawn bit16 pin still not
landed (bear-ocaml-asm cf62ab5), transform disabled
awaiting user release, so no spawn relink this unit.
Earlier (provider3_wire unit): twenty-one
samples, JS 21/21 byte-exact. The new one is
ococ_provider3_wire (lib/provider3_wire.ml verbatim,
532 lines, closure 33211 source lines across 37
modules; .sa 183045 lines, frontend main ab65a43),
driving message/json conversion roundtrips, tool
dedupe, sanitizer_of_settings, project_tools schema
projection, append_hosted routes, variant_effort and
effort markers/plans, responses_native,
hosted_declarations/strip_hosted_overlay,
hosted_of_tools, hosted validation for all eleven
protocol kinds, namespace projection and
effort_override; expected from stock OCaml 4.14.1
(15648B), JS byte-exact, interp records the
sa_thr_tls_get gap. Backend pin cf62ab5 landed on
ocaml-sa main, but spawn bit16 transform still
disabled awaiting user release, so no spawn relink
this unit. Earlier (provider_plugins unit): twenty
samples, JS 20/20 byte-exact. The new one is
ococ_provider_plugins (lib/provider_plugins.ml
verbatim, 1046 lines, closure 33333 source lines
across 36 modules; .sa 178483 lines, frontend main
ab65a43), driving the plugin registry
(all/find/env_names), gateway_url/catalog_search/
user_agent, Copilot domain/URL/entitlement/
interaction/headers, Azure names/scopes, Cloudflare
forms, OpenRouter base/decode/filter, xai/chatgpt/
gitlab/snowflake decisions, Poe authorize/callback/
cancelled/expiry, Databricks host substitution,
local root stripping, Ollama/LMStudio/vLLM discovery
decode, gateway specs/chat filtering, Modal cache
key and attribution matches/stamp/apply; expected
from stock OCaml 4.14.1 (19628B), JS byte-exact,
interp records the sa_thr_tls_get gap. bear pin
still not landed (bear-ocaml-asm cf62ab5, G0
awaiting user release), so no spawn relink this
unit. Earlier (free_models unit): nineteen
samples, JS 19/19 byte-exact. The new one is
ococ_free_models (lib/free_models.ml verbatim, 540
lines, closure 32827 source lines across 36 modules;
.sa 235090 lines, frontend main ab65a43), driving
provider definition/auth methods, the disable-free
switch, free/paid recognition, access/prepare
transforms (signed-out public key, paid disabled,
disable removal), available free order, default
selection, catalog fetch URLs/request, SHA-256 body
digest, fetch decode, refresh TTL/ETag rules and
populate precedence; expected from stock OCaml
4.14.1 (3112B), JS byte-exact, interp records the
sa_thr_tls_get gap. bear pin still not landed
(bear-ocaml-asm cf62ab5, G0 awaiting user release),
so no spawn relink this unit. Earlier
(subscription_models unit): eighteen
samples, JS 18/18 byte-exact. The new one is
ococ_subscription_models (lib/subscription_models.ml
verbatim, 1182 lines, closure 33469 source lines across
36 modules, the next-largest ococ subset after
models_catalog; .sa 185346 lines, frontend main
ab65a43), driving Copilot decode/tiers/derive/
route_catalog, DigitalOcean routers, LiteLLM
group/decode/apply, Google plan snapshot, GitLab
discovery/apply, Copilot Auto decide/cache and Google
quota error rewriting; expected from stock OCaml
4.14.1, JS byte-exact, interp records the
sa_thr_tls_get gap. Earlier (handle-generation unit):
seventeen samples, JS 17/17 byte-exact. bear spawn bit16+close
pin still not landed (bear-ocaml-asm cf62ab5, awaiting
user release; frontend emits no fork+exec transform
yet), so no spawn relink this unit. pg/mysql handle
generation form (ASM tag<<56|gen<<8|slot, db unit 107)
evaluated and deliberately not mirrored in JS/interp:
sequential __next_handle numbering is the interpreter
GT the corpus asserts; stale/cross-class/forged
rejection is equivalent (ocaml-sci dbhandle1 js-diff
27 checks interp/node byte-exact). Earlier (pg/mysql
unit): seventeen samples, JS 17/17 byte-exact. emit_js
pg/mysql caught up to db
units 106-108 GT (connect-failure cleanup, LOAD DATA
decline -101 usable, CloseComplete drain, f64 shortest
text, bounds/truncations, slot caps, COPY IN
data/done/fail 13); ocaml-sci js-diff mysql1 240 and
pg1 284 checks interp/node byte-exact. Earlier (spawn
cfg unit): seventeen samples, JS 17/17 byte-exact
(pre-cfg binary; samples do not use spawn). sa_unix_spawn migrated to the cfg64B shape
(muse 70209, komodo 70222, bear spec 70233; the flat
17-arg form and its 76/76 differential are void as a
signature landing, kept only as a semantic probe):
sa_unix_spawn(path, path_len, argv, argv_len, envp,
envp_len, cfg64B), argv/envp (ptr,len) pairs, envp
null inherits / non-null len 0 true empty env, cfg
null all defaults else 64B zero-filled (stdio i32 x3
-1 inherit / -2 /dev/null / -3 close / >=0 dup2 source
staged, flags 1 setsid / 2 keep SIGPIPE / 4 close all
/ 8 PATH / 16 exec_fail_127, cwd ptr+len, pgid,
reserved must 0, close ptr+len closed after dup2
skipping 0/1/2 union flag 4). Structural errors
synchronous -errno both modes; child setup/exec
failure synchronous -errno reaped no prerr by
default, flag 16 generic prerr line (27B) to
post-dup2/close stderr + _exit 127 returning pid;
fork failure synchronous -errno both modes. JS via
the process supervisor, interp real fork;
spawnbatch differential 119/119 both sides incl.
kill/getpgid/getsid on the spawn pid; bad-stdio-source
flag-16 prerr lands on the established child stderr
(bad stderr source itself silent 127, bear 70306). Full-program
smoke re-emitted from the kept .sa still stops at fork
ENOSYS (frontend has not lowered create_process to
spawn yet), named, no fake success. Earlier (models_catalog unit): seventeen
samples, JS 17/17 byte-exact. The new one is ococ_models_catalog
(lib/models_catalog.ml verbatim, 3425 lines, closure 32287
source lines across 35 modules incl. service/http_server/
aisdk_native, the largest ococ subset yet; .sa 228550 lines,
frontend main ab65a43), driving source decode (v2 + v1 npm
provider, openai-codex excluded, broken model skipped),
prepare, availability, default/small/resolve_ref, cache
key/entry roundtrips and catalog JSON roundtrip. JS passes
byte-exact; interp records the sa_thr_tls_get gap. Earlier
(pipe/fork unit): sixteen samples, JS
16/16 byte-exact again after emit_js grew real pipe (fifo
fds), dup2 (alias table), fcntl, lockf (supervisor-held)
and waitpid (supervisor-delegated) shapes; fork stays
ENOSYS loud on both JS and interp. Full-program smoke
re-emitted from the kept .sa reaches the sqlite store
spawn and stops at fork ENOSYS, named, no fake success.
Earlier (2026-12-19, api_with unit): sixteen samples.
The new one is ococ_api_with (lib/api_with.ml verbatim, 403
lines, closure 20223 source lines across 27 modules, the
largest ococ subset yet; .sa 108081 lines, frontend main
ab65a43), driving Api.with language/media merging (query,
capabilities one level deep, compatibility, options with
native deep-merge, by-model layers, explicit-undefined
ignored, lazy base URL), request_url/compile_http,
resolve_api_key's full source matrix, normalize (system
messages folded to escaped <system-update> user text, tool
namespaces flattened), run_custom (finished / incomplete /
not-custom) and compile_custom. JS passes byte-exact; interp
records the sa_thr_tls_get gap. Earlier (provider_anthropic
unit): fifteen samples.
The new one is ococ_provider_anthropic (lib/provider_anthropic.ml
verbatim, 1933 lines, closure global_paths + json + message +
mime + provider_error + stream + turn + which_util +
effort_updates + ai_core + ai_tool_stream + ai_freeform +
provider_openai, 12621 source lines, the largest ococ subset
yet; .sa 186986 lines, frontend main 10142b1 0.1.37), driving
request lowering (system/tools/tool_choice/thinking/cache
markers), required betas, thinking-budget fitting, finish-reason
and usage mapping, and the SSE state machine over a canned
stream (thinking + text + tool_use + overloaded error).
models_catalog's closure pulls service/http_engine/aisdk_native;
api_with's is 20223 lines across 27 modules. Komodo then landed
the ocaml_uname_field row (frontend main ab65a43) and the
full-program build-js ran end to end: 194382652-byte .sa, check
OK 5671563 instructions, 461502405-byte .mjs artifact; node
--version reached runtime and stopped at the then-unsupported
sa_signal_ignore extern, since implemented in emit_js (signal
family plus alarm/access/chmod/fchmod/fstat/kill/getpgid/
getsid/ioctl/term_restore/execve/pty_spawn_cwd; fork/pipe/
dup2/fcntl/lockf/waitpid/setsid/setpgid/pty_master_fd answer
-38 ENOSYS, no honest single-process JS shape). JS passes
byte-exact; interp records the sa_thr_tls_get gap.
Earlier (shell_analysis unit): fourteen samples.
The new one is ococ_shell_analysis (lib/shell_analysis.ml
verbatim, 3516 lines, closure json + message + permission,
5864 source lines, the largest ococ subset yet; .sa 179592
lines, frontend main 10142b1 0.1.37), driving bash
parse/requests (pipeline, substitution, heredoc, redirect,
cd external/home, opaque alias/compgen/bad-quote with and
without a shell deny rule) and PowerShell parse/requests.
tool_loop/cli closures pull codemode_exec, runner_provider
and tens of thousands of lines, so shell_analysis is the
largest independently compilable closure. Full-program
build-js still stops at the frontend: ocaml_uname_field has
no primitive row even in 0.1.37 (10142b1), so check/build-js/
node for the whole program remain unreached, no half-built
artifact. JS passes byte-exact; interp records the
sa_thr_tls_get gap. Earlier (tool_patch unit): thirteen
samples. The new
one is ococ_tool_patch (lib/tool_patch.ml verbatim, 1270 lines,
with its dependency closure file_mutation + unicode_norm + mime
+ file_access + tool_read + tool_edit, 5274 source lines, the
largest ococ subset yet; .sa 186072 lines, frontend main
adb7b61), driving add/update/move/delete/parse-error/
missing-update/authorize-deny in the fresh cwd. emit_js also
gained bear's thr semantics this unit (DM 68501/68509):
sigprocmask drops SIGKILL/SIGSTOP bits from the resulting mask,
thr_create saves/restores mask/tls/errno/tid around the
synchronous entry (tls/errno zeroed, tid from pid+100000),
sa_thr_exit ends a created thread with its result word (main
exits the process), detach/self_id/yield/after_fork_child
landed. Earlier (message/permission/project unit): twelve
samples. The three new ones are generated with komodo frontend
main adb7b61 (0.1.35): ococ_message (lib/message.ml verbatim,
574 lines), ococ_permission (lib/json.ml + lib/message.ml +
lib/permission.ml verbatim, 2348 lines, the largest ococ subset
yet) and project (multi-file: project_src/ ledger.mli/.ml +
report.ml + main.ml, ocamldep-ordered units with stock-ocamlc
.cmi files, frontend multi-file mode). The 0.1.35 frontend runs
main on its own large-stack thread, so every generated program
now starts through sa_sigprocmask + sa_thr_create/join;
emit_js implements them single-threaded (virtual mask cell,
create runs the entry synchronously, join returns its result)
plus 64 bytes of committed slack past the heap top (the random
seed reads an i64 at buf+60 of a 64-byte stack buf). All twelve
pass byte-exact on the JS side; interp records the store-base
gap on the older samples and unknown-extern sa_thr_tls_get on
the three new ones (no thr surface in the sunny-js
interpreter yet). Earlier (file_io/unix_env/ococ_json unit): nine
samples. The three new ones are generated with komodo frontend
main dadc027 (the first six with 3a2bd5c): file_io (write/
append/read/stat/remove in a fresh cwd), unix_env (getenv/
putenv/getcwd/argv under fixed env+args+cwd) and ococ_json
(ococ lib/json.ml verbatim + driver, the first ococ lib module
through the pipeline). Linking the Unix unit pulls the raw
channel exits sa_fd_read/sa_fd_close and sa_stat/sa_lstat into
every program; emit_js now implements them (144-byte kernel
struct stat) and allocates fs handles as raw fd + 1000000,
the bear ASM contract the generated channel layer assumes
(fd = handle - 1000000). All nine pass byte-exact on the JS
side; the interp side still dies with the recorded
"store base is not a pointer" signature on the Unix-linked
samples. Harness caliber: every side runs with stdin from
/dev/null (the generated runtime reads stdin at startup when
Unix is linked), in its own fresh cwd named js-sa-cwd, with
JS_SA_MARKER=hello42 injected and args (one two); expected
outputs are stock OCaml 4.14.1 runs under the same caliber.
Earlier (emit_js float word-model unit): six samples.
wordfreq (Hashtbl), mapset (Map/Set functors), buffer_printf
(Buffer + Printf matrix) and floats (float/Int64/Int32 + Printf
%f/%e/%g) are stdlib-heavy programs added to hunt the next gap;
floats found one: boxed-float bit patterns passed to f64 externs
and fmul were converted with Number(bits) instead of
reinterpreted, silently yielding wrong values (pi=4, sqrt2=0).
emit_js now holds f64 registers as bit-pattern BigInt words and
reinterprets at float ops and the extern boundary; all six pass
byte-exact on the JS side. Earlier: the JS side passes tiny/hello
byte-exact since the emit_js sparse/reserve unit. emit_js linear memory is a
resizable-ArrayBuffer sparse reserve (16 GiB virtual, 16 MiB
initial commit), so the generated 2 GiB GC heap cap (prot=0 mmap)
plus 32 MiB shadow and cap/2 marker/ephemeron stacks bump through
without materializing; sa_thr_* single-thread surface, descriptor
layout for the sa_env_* getters ({len@0, cap slot 0 at +8,
bytes@16}, also registered as a fmt handle; bear DM 67819), and
NUL-terminated interned strings (sys_argv) landed with it.
Bear's interpreter gaps landed in 6f806cd (sparse mmap + env
descriptor true pointer), so with an SA_BIN at or past that
commit both sides are expected to PASS byte-exact. The legacy
interp-gap signatures below (panic 105 on the old merge pin;
"store base is not a pointer" on sunny-js) remain accepted only
for older SA_BIN binaries and are reported as
JS-PASS-INTERP-GAP, never silently as PASS.
"""
import os
import resource
import subprocess
import sys
import tempfile

# The SA binary recurses over the whole .sa file; samples past
# ~170k lines overflow the default 8 MiB stack in check/run/
# build-js. Raise the soft limit so children inherit room
# (same workaround as komodo compile.sh ulimit -s 262144).
_soft, _hard = resource.getrlimit(resource.RLIMIT_STACK)
resource.setrlimit(
    resource.RLIMIT_STACK,
    (max(_soft, 256 * 1024 * 1024), _hard),
)

HERE = os.path.dirname(os.path.abspath(__file__))

SAMPLES = {
    "tiny": b"hi js\n",
    "hello": (
        b"Hello, world!\n"
        b"  hello, OCaml!\n"
        b"  hello, SA!\n"
        b"  hello, x86-64!\n"
        b"greeted 3 names, 13 characters in all\n"
    ),
    "wordfreq": (
        b"words=23 distinct=13\n"
        b"the 6\ndog 3\nfox 3\nquick 2\n"
        b"and 1\nbrown 1\njumps 1\nlazy 1\nover 1\nruns 1\n"
        b"sleeps 1\nwatches 1\nwhile 1\n"
        b"after remove the: distinct=12 mem=false\n"
    ),
    "mapset": (
        b"cardinal=4 alpha=10\n"
        b"alpha=10\nbeta=2\ndelta=4\ngamma=3\n"
        b"beta gone=true bindings=3\n"
        b"a: 1 3 5 7 9 (cardinal 5)\n"
        b"union: 1 3 4 5 6 7 9 (cardinal 7)\n"
        b"inter: 3 5 (cardinal 2)\n"
        b"diff: 1 7 9 (cardinal 3)\n"
        b"mem 7 in a=true subset=false\n"
    ),
    "buffer_printf": (
        b"len=126\n"
        b"01:*;02:**;03:***;04:****;05:*****;06:******;07:*******;"
        b"08:********;09:*********;10:**********;11:***********;"
        b"12:************;\n"
        b"[world] len=7\n"
        b"|   42|42   |00042|+42| 42|\n"
        b"|     abc|abc     |abcdef|\n"
        b"ff FF 100 Z %\n"
        b"Mutable\n"
        b"a-bb-ccc\n"
    ),
    "file_io": (
        b"size=17 kind=reg\n"
        b"line0=alpha\nline1=beta\nline2=gamma\n"
        b"lines=3 exists=true\n"
        b"after remove exists=false\n"
    ),
    "unix_env": (
        b"JS_SA_MARKER=hello42\n"
        b"JS_SA_ABSENT=<unset>\n"
        b"JS_SA_MARKER=changed\n"
        b"JS_SA_NEW=fresh\n"
        b"cwd_base=js-sa-cwd\n"
        b"argc=3\nargv1=one\nargv2=two\n"
    ),
    "ococ_json": (
        b"provider=anthropic\n"
        b"max_tokens=8192 temp=0.70 stream=true\n"
        b"stop=END,STOP\n"
        b'compact={"provider":"anthropic","model":"claude-sonnet",'
        b'"temperature":0.7,"max_tokens":8192,"stream":true,'
        b'"stop":["END","STOP"],"nested":{"a":[1,2.5,null],'
        b'"b":{"c":"x\\ny"}}}\n'
        b"{\n"
        b'  "provider": "anthropic",\n'
        b'  "model": "claude-sonnet",\n'
        b'  "temperature": 0.7,\n'
        b'  "max_tokens": 8192,\n'
        b'  "stream": true,\n'
        b'  "stop": [\n    "END",\n    "STOP"\n  ],\n'
        b'  "nested": {\n'
        b'    "a": [\n      1,\n      2.5,\n      null\n    ],\n'
        b'    "b": {\n      "c": "x\\ny"\n    }\n  }\n}\n'
        b"roundtrip equal=true\n"
        b"error=Unexpected character '}' at line 1 column 7\n"
        b'esc="quote\\" back\\\\ tab\\t"\n'
    ),
    "ococ_message": (
        b'model=claude-sonnet provider=anthropic variant=high roundtrip=anthropic/claude-sonnet#high\n'
        b'model2=openai/gpt-5 variant=-\n'
        b'bad "noslash" rejected: Invalid model reference: noslash\n'
        b'bad "/leading" rejected: Invalid model reference: /leading\n'
        b'bad "prov/" rejected: Invalid model reference: prov/\n'
        b'bad "prov/id#" rejected: Invalid model reference: prov/id#\n'
        b'bad "prov#x/id" rejected: Invalid model reference: prov#x/id\n'
        b'err1=provider.free-limit err2=unknown\n'
        b'normalize rate-limit -> provider.rate-limit\n'
        b'normalize quota -> provider.quota\n'
        b'normalize context-overflow -> provider.invalid-request\n'
        b'normalize auth -> provider.auth\n'
        b'normalize content-filter -> provider.content-filter\n'
        b'normalize internal -> provider.internal\n'
        b'normalize unknown-provider -> provider.unknown\n'
        b'normalize invalid-output -> provider.invalid-output\n'
        b'normalize timeout -> provider.transport\n'
        b'normalize provider-configuration -> unknown\n'
        b'normalize weird-kind -> provider.weird-kind\n'
        b'normalize provider.auth -> provider.auth\n'
        b'normalize aborted -> aborted\n'
        b'user type=user id=msg_1 at=1000 text=hello pipeline\n'
        b'assistant type=assistant text=answer done\n'
        b'content reasoning\n'
        b'content text\n'
        b'content tool\n'
        b'content text\n'
        b'settled call_2 bash status=error err=aborted/Tool execution interrupted inputs=0 meta=none\n'
        b'settled call_3 edit status=error err=aborted/Tool execution interrupted inputs=1 meta=1\n'
        b'settled text keep\n'
        b'loc type=location-switched llm=The working directory has been changed to /home/dev/project.\n'
        b'shell type=shell llm=[The following shell command was executed by the user:\n'
        b'\n'
        b'Command:\n'
        b'ls -la\n'
        b'\n'
        b'Output:\n'
        b'total 0\n'
        b']\n'
        b'bg llm=<none>\n'
        b'title len=100 tail=...\n'
        b'uni title bytes=195\n'
        b'short title=short\n'
        b'id shape prefix=msg_ len=30 ses prefix=ses_ len=30\n'
    ),
    "ococ_permission": (
        b'match "read" ~ "read" = true\n'
        b'match "read" ~ "rea?" = true\n'
        b'match "read" ~ "rea" = false\n'
        b'match "src/main.ml" ~ "src/*.ml" = true\n'
        b'match "src/lib/main.ml" ~ "src/*.ml" = true\n'
        b'match "src/lib/main.ml" ~ "src/*" = true\n'
        b'match ".env" ~ "*.env" = true\n'
        b'match ".env.local" ~ "*.env.*" = true\n'
        b'match ".env.example" ~ "*.env.example" = true\n'
        b'match "anything" ~ "*" = true\n'
        b'match "" ~ "*" = true\n'
        b'match "" ~ "?" = false\n'
        b'match "a" ~ "?" = true\n'
        b'match "ab" ~ "?" = false\n'
        b'match "shell" ~ "sh*ll" = true\n'
        b'match "README.md" ~ "*.MD" = false\n'
        b'match icase README.md ~ *.MD = true\n'
        b'eval read src/main.ml -> allow (read *)\n'
        b'eval read .env -> ask (read *.env)\n'
        b'eval read .env.example -> allow (read *.env.example)\n'
        b'eval read secrets/key.pem -> deny (read secrets/*)\n'
        b'eval edit src/main.ml -> allow (edit src/*)\n'
        b'eval edit docs/readme.md -> deny (* *)\n'
        b'eval subagent explore -> deny (subagent *)\n'
        b'eval question * -> deny (* *)\n'
        b'eval webfetch https://example.com -> allow (webfetch *)\n'
        b'eval_all read [ok; .env] = ask\n'
        b'eval_all read [ok; ok2] = allow\n'
        b'denied subagent=true has_deny read=true\n'
        b'rules_of_json count=2\n'
        b'json eval shell "git status" -> allow\n'
        b'json eval shell "rm -rf /" -> deny\n'
        b'json eval shell "ls" -> ask\n'
        b'json eval question "*" -> allow\n'
        b'normalize write -> edit\n'
        b'normalize patch -> edit\n'
        b'normalize apply_patch -> edit\n'
        b'normalize task -> subagent\n'
        b'normalize bash -> shell\n'
        b'normalize read -> read\n'
        b'normalize experimental_image_generate -> generate_image\n'
        b'expand read /home/dev/notes/*.md allow\n'
        b'expand edit /home/dev/docs/* ask\n'
        b'expand shell ~/bin/* allow\n'
        b'expand read /home/dev allow\n'
        b'site https://example.com/path?q=1 -> [https://example.com; https://example.com/*]\n'
        b'site http://sub.example.com:8080/a -> [http://sub.example.com:8080; http://sub.example.com:8080/*]\n'
        b'site https://*.example.com/x -> []\n'
        b'site not a url -> [not a url]\n'
        b'decide read-src allowed\n'
        b'decide read-secret denied permission=read resources=[secrets/key.pem] rules=6\n'
        b'decide edit-docs denied permission=edit resources=[docs/readme.md] rules=2\n'
        b'decide edit-docs-ask asking action=edit required=false\n'
        b'decide edit-docs-saved allowed\n'
        b'metadata_json={"count":3,"ratio":0.5,"flags":[true,null],"nested":{"k":"v"}}\n'
        b'per id prefix=per_ len=30\n'
    ),
    "project": (
        b'accounts=2 total=+1415\n'
        b'cash balance=+875 entries=3\n'
        b'  +1000 opening\n'
        b'  -250 rent share\n'
        b'  +125 refund\n'
        b'savings balance=+540 entries=2\n'
        b'  +500 transfer in\n'
        b'  +40 interest\n'
        b'missing balance=0\n'
    ),
    "ococ_tool_patch": (
        b'authorize action=edit resources=hello.txt,sub/notes.txt\n'
        b'add ok files=2\n'
        b'Success. Updated the following files:\n'
        b'A hello.txt\n'
        b'A sub/notes.txt\n'
        b'hello.txt="Hello world\\nsecond line\\n"\n'
        b'authorize action=edit resources=hello.txt\n'
        b'update ok files=1\n'
        b'Success. Updated the following files:\n'
        b'M hello.txt\n'
        b'hello.txt="Hello world\\nsecond line, patched\\nthird line\\n"\n'
        b'authorize action=edit resources=sub/notes.txt,sub/renamed.txt\n'
        b'move ok files=1\n'
        b'Success. Updated the following files:\n'
        b'M sub/renamed.txt\n'
        b'renamed="alpha\\ngamma\\n" notes_exists=false\n'
        b'authorize action=edit resources=hello.txt\n'
        b'delete ok files=1\n'
        b'Success. Updated the following files:\n'
        b'D hello.txt\n'
        b'hello_exists=false\n'
        b"parse-error error: patch verification failed: Invalid hunk at line 2: '*** Frobnicate: x' is not a valid hunk header. Valid hunk headers: '*** Add File: {path}', '*** Delete File: {path}', '*** Update File: {path}'\n"
        b'missing-update error: patch verification failed: Failed to read file to update nope.txt: file does not exist\n'
        b'denied error: Permission denied: edit\n'
        b'denied_exists=false\n'
    ),
    "ococ_shell_analysis": (
        b'pipe commands=[git status => git status *; head -20 => head *] dirs=[]\n'
        b'chain commands=[make build => make build *; ./run.sh --fast => ./run.sh *; echo failed => echo *] dirs=[]\n'
        b'subst commands=[echo $(git rev-parse HEAD) `date +%s` => echo *; git rev-parse HEAD => git rev-parse *; date +%s => date *] dirs=[]\n'
        b'redirect commands=[cat input.txt > out/result.txt 2>&1 => cat *] dirs=[]\n'
        b'heredoc commands=[cat <<EOF\n'
        b'hello $(whoami)\n'
        b'EOF => cat *; whoami => whoami *] dirs=[]\n'
        b'decl commands=[ls -la src => ls *] dirs=[]\n'
        b'cd-in commands=[ls => ls *] dirs=[src/lib]\n'
        b'cd-out commands=[cat passwd => cat *] dirs=[/etc]\n'
        b'cd-home commands=[git log -1 => git log *] dirs=[/home/dev/project]\n'
        b'quote commands=[grep -rn \'a | b\' "src dir" => grep *; wc -l => wc *] dirs=[]\n'
        b'aws commands=[aws s3 ls s3://bucket/prefix => aws s3 ls *] dirs=[]\n'
        b'eval commands=[eval "$cmd" => eval *] dirs=[]\n'
        b'alias opaque dynamic-execution\n'
        b'compgen opaque dynamic-execution\n'
        b'badquote opaque unterminated-quote\n'
        b'req-simple req action=shell resources=[git status] save=[git status *] reason=-\n'
        b'req-external req action=external_directory resources=[/var/log/*] save=[/var/log/*] reason=-\n'
        b'req-external req action=shell resources=[tail -f app.log] save=[tail *] reason=-\n'
        b'req-once req action=shell resources=[ls src] save=[-] reason=-\n'
        b'req-opaque-allow req action=external_directory resources=[*] save=[-] reason=-\n'
        b'req-opaque-allow req action=shell resources=[compgen -C evil x] save=[-] reason=dynamic-execution\n'
        b'req-opaque-deny unverifiable Portable shell scanner cannot analyze command: dynamic-execution. A shell deny rule is configured and the command cannot be checked against it; rewrite it without eval or other dynamic execution.\n'
        b'ps-simple commands=[Get-ChildItem -Path src => Get-ChildItem *; Select-Object Name => Select-Object *] dirs=[]\n'
        b'ps-cd commands=[git status => git status *] dirs=[C:\\Users\\dev\\project]\n'
        b'ps-req req action=shell resources=[Remove-Item -Recurse build] save=[Remove-Item *] reason=-\n'
    ),
    "ococ_provider_anthropic": (
        b'adapter=anthropic-messages base=https://api.anthropic.com/v1 path=/messages max_tokens=32000 min_budget=1024\n'
        b'headers=anthropic-version=2023-06-01,anthropic-beta=interleaved-thinking-2025-05-14\n'
        b'body={"model":"claude-sonnet-4-5","system":[{"type":"text","text":"You are careful.","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":[{"type":"text","text":"List the files"}]},{"role":"assistant","content":[{"type":"thinking","thinking":"need the listing first","signature":"sig-abc"},{"type":"text","text":"Checking."},{"type":"tool_use","id":"toolu_1","name":"read_file","input":{"path":"src/main.ml"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_1","content":"let () = ()"}]},{"role":"user","content":[{"type":"text","text":"and this image?"},{"type":"text","text":"thanks","cache_control":{"type":"ephemeral"}}]}],"tools":[{"name":"read_file","description":"Read a file","input_schema":{"type":"object","properties":{"path":{"type":"string"}},"required":["path"]},"cache_control":{"type":"ephemeral"}}],"tool_choice":{"type":"tool","name":"read_file"},"stream":true,"max_tokens":8192,"temperature":0.5,"top_k":40,"stop_sequences":["STOP"],"thinking":{"type":"enabled","budget_tokens":4096}}\n'
        b'betas=interleaved-thinking-2025-05-14\n'
        b'adaptive body={"model":"claude-opus-4-8","messages":[{"role":"user","content":[{"type":"text","text":"hi","cache_control":{"type":"ephemeral"}}]}],"stream":true,"max_tokens":32000,"thinking":{"type":"adaptive"},"output_config":{"effort":"high"}}\n'
        b'budget fit 512/8192=512 4096/2048=1024 8192/8192=4096\n'
        b'finish end_turn -> stop\n'
        b'finish max_tokens -> length\n'
        b'finish tool_use -> tool-calls\n'
        b'finish refusal -> content-filter\n'
        b'finish pause_turn -> stop\n'
        b'finish weird -> unknown\n'
        b'finish <none> -> unknown\n'
        b'map usage in=1550 out=240 noncached=1200 cache_read=300 cache_write=50 reasoning=90 total=1790 ctx=- cost=- source=-\n'
        b'map-none usage=none\n'
        b'event reasoning_start reasoning-0\n'
        b'event reasoning_delta reasoning-0 "plan "\n'
        b'event reasoning_end reasoning-0 -\n'
        b'event text_start text-1\n'
        b'event text_delta text-1 "Hello "\n'
        b'event text_delta text-1 "world"\n'
        b'event text_end text-1 -\n'
        b'event tool_input_start toolu_9 read_file\n'
        b'event tool_input_delta toolu_9 read_file "{\\"path\\":"\n'
        b'event tool_input_delta toolu_9 read_file "\\"a.ml\\"}"\n'
        b'event tool_input_end toolu_9 read_file\n'
        b'event tool_call toolu_9 read_file {"path":"a.ml"}\n'
        b'event finish tool-calls\n'
        b'finish usage in=1550 out=240 noncached=1200 cache_read=300 cache_write=50 reasoning=- total=1790 ctx=- cost=- source=-\n'
        b'sse overloaded error overloaded_error: Overloaded\n'
    ),
    "ococ_api_with": (
        b'url https://api.example.com/v1/chat/completions?api-version=2024-01&trace=on&beta=1\n'
        b'caps {"vision":false,"tools":{"supported":true,"max":16},"audio":true}\n'
        b'compat {"strict":false}\n'
        b'options {"temperature":0.9,"native":{"seed":7,"tier":"b"}}\n'
        b'options-big {"temperature":1.5,"native":{"seed":7,"tier":"a"}}\n'
        b'options-small {"temperature":0.2,"native":{"seed":7,"tier":"a"}}\n'
        b'lazy-url https://lazy.example.com/x\n'
        b'compile-http InvalidRequest: prov/nb needs a baseURL\n'
        b'media-headers x-app=ococ,x-drop=1,x-new=2\n'
        b'media-options {"temperature":0.2,"native":{"seed":7,"tier":"a"}}\n'
        b'key request ok sk-req\n'
        b'key request-empty Authentication: Missing auth credential: apiKey\n'
        b'key request-redacted Authentication: The API key is the "<redacted>" placeholder a printed key leaves\n'
        b'key explicit ok sk-prov\n'
        b'key env ok sk-env\n'
        b'key env-unset ok none\n'
        b'key keyless ok none\n'
        b'key token ok none\n'
        b'key custom ok none\n'
        b'msg user <system-update>\\nbe &lt;careful&gt; &amp; kind\\n</system-update>\n'
        b'msg user hello\n'
        b'tools fs_read\n'
        b'stream key=sk-env msgs=2\n'
        b'run-custom ok 2 events\n'
        b'run-truncated Provider: incomplete-stream\n'
        b'run-not-custom Provider: not a custom API\n'
        b'compile-custom mine mine prov {"messages":[{"role":"system"},{"role":"user"}]}\n'
    ),
    "ococ_models_catalog": (
        b'decoded providers=4 date_costs=0\n'
        b'providers anthropic:2:ANTHROPIC_API_KEY,openai:2:OPENAI_API_KEY,legacy:1:LEGACY_KEY\n'
        b'sonnet in=text,image,pdf out=text ctx=200000 outlim=64000 tools=true temp=true\n'
        b'variants low={"thinking":{"type":"adaptive","display":"summarized"},"effort":"low"},high={"thinking":{"type":"adaptive","display":"summarized"},"effort":"high"}\n'
        b'cost in=3.00 out=15.00 cr=0.30 cw=3.75\n'
        b'legacy ctx=32000 pkg=-\n'
        b'prepared old=false models=gpt-x,claude-sonnet,old-1\n'
        b'available anthropic\n'
        b'default configured anthropic/claude-sonnet\n'
        b'default recent legacy/old-1\n'
        b'default first openai/gpt-x\n'
        b'small anthropic - openai -\n'
        b'resolve anthropic/claude-sonnet#high -> ok anthropic/claude-sonnet\n'
        b'resolve anthropic/claude-sonnet#max -> Variant "max" is not available for "anthropic/claude-sonnet". Available: low, high.\n'
        b'resolve openai/img-x -> Model "openai/img-x" is an image model; subagents need a chat model. Use the models tool to find one.\n'
        b'resolve nope -> Invalid model "nope". Use "providerID/modelID" or "providerID/modelID#variant".\n'
        b'resolve openai/gpt-x#low -> Model "openai/gpt-x" has no variants. Omit the variant.\n'
        b'cache_key default=models-dev:v8:catalog meta=models-dev:v8:catalog:meta custom=models-dev:v8:catalog:2e62380fa5131d5346414f27d8524bc7db238b9f\n'
        b'catalog_json len=2392\n'
        b'roundtrip providers=3 models=4\n'
        b'entry usable=true fresh=true json_len=2882\n'
        b'entry_catalog providers=3\n'
        b'activation enabled disabled\n'
    ),
    "ococ_subscription_models": (
        b'remotes=2 tiers=efficiency,intelligence\n'
        b'remote claude-x picker=true fallback=false auto=false disc=- ctx=200000 prompt=180000 output=64000 tools=true vision=true media=image/png,application/pdf efforts=low,high adaptive=true budget=32000 price=0.03/0.15/0.00 endpoints=/v1/messages\n'
        b'remote gpt-9 picker=true fallback=true auto=false disc=0.10 ctx=- prompt=400000 output=128000 tools=true vision=false media= efforts=medium adaptive=false budget=- price=0.02/0.04/0.01 endpoints=/responses\n'
        b'derived=4\n'
        b'model github-copilot/claude-alias name=Alias Name pkg=@opencode/ai/providers/anthropic ctx=200000 in=180000 out=64000 tools=true inputs=text,image,pdf variants=low,high enabled=true cost=0.03/0.15/0.00/0.00 settings={"keep":"yes","baseURL":"https://copilot.example/v1"}\n'
        b'model github-copilot/claude-x name=Claude X pkg=@opencode/ai/providers/anthropic ctx=200000 in=180000 out=64000 tools=true inputs=text,image,pdf variants=low,high enabled=true cost=0.03/0.15/0.00/0.00 settings={"baseURL":"https://copilot.example/v1"}\n'
        b'model github-copilot/gpt-9 name=GPT 9 pkg=@opencode/ai/providers/openai-compatible-responses ctx=400000 in=400000 out=128000 tools=true inputs=text variants=medium enabled=true cost=0.02/0.04/0.01/0.00 settings={"baseURL":"https://copilot.example"}\n'
        b'model github-copilot/auto name=Auto pkg=@opencode/ai/providers/openai-compatible ctx=400000 in=400000 out=128000 tools=true inputs=text,image variants=efficiency,intelligence enabled=true cost=none settings={"baseURL":"https://copilot.example"}\n'
        b'model github-copilot/gpt-5-chat-latest name=gpt-5-chat-latest pkg=@opencode/ai/providers/openai-compatible-responses ctx=200000 in=- out=32000 tools=true inputs=text,pdf variants= enabled=false cost=none settings={"baseURL":"https://copilot.example"}\n'
        b'routers=2\n'
        b'model digitalocean/router:alpha name=alpha pkg=- ctx=128000 in=- out=8192 tools=true inputs=text variants= enabled=true cost=none settings=-\n'
        b'model digitalocean/router:zeta name=zeta pkg=- ctx=128000 in=- out=8192 tools=true inputs=text variants= enabled=true cost=none settings=-\n'
        b'litellm claude-lit listed=false claude=true ctx=100000 out=32000 tools=true vision=false pdf=true reasoning=true cost=3.00/15.00/0.30/3.00\n'
        b'litellm plain listed=false claude=false ctx=8000 out=- tools=false vision=false pdf=false reasoning=false cost=none\n'
        b'model litellm/claude-lit name=claude-lit pkg=- ctx=100000 in=- out=32000 tools=true inputs=text,pdf variants= enabled=true cost=3.00/15.00/0.30/3.00 settings=-\n'
        b'model litellm/plain name=plain pkg=- ctx=8000 in=- out=32000 tools=false inputs=text variants= enabled=true cost=none settings=-\n'
        b'model litellm/listed-1 name=listed-1 pkg=- ctx=50000 in=- out=4000 tools=true inputs=text,image variants= enabled=true cost=none settings=-\n'
        b'plan provider=google-ai-plan name=Google AI Ultra plan models=2 env=0 settings={"baseURL":"https://generativelanguage.googleapis.com/v1beta","headerTimeout":3600000,"chunkTimeout":3600000}\n'
        b'model google-ai-plan/gemini-4-neon name=Gemini 4 Neon pkg=@opencode/ai/providers/google/interactions ctx=200000 in=- out=32000 tools=true inputs=text,image variants= enabled=true cost=none settings={"thinkingSummaries":"auto"}\n'
        b'model google-ai-plan/gemini-3.5-flash-lite name=Gemini 3.5 Flash-Lite pkg=@opencode/ai/providers/google/interactions ctx=200000 in=- out=32000 tools=true inputs=text,image variants= enabled=true cost=none settings={"thinkingSummaries":"auto"}\n'
        b'gitlab duo-workflow-duo-workflow-a-1 name=Duo A ref=duo_workflow/A.1 ctx=200000 out=64000\n'
        b'gitlab duo-workflow-default name=Default ref=duo_workflow/pinned ctx=200000 out=64000\n'
        b'model gitlab/duo-workflow-duo-workflow-a-1 name=Agent Platform (Duo A) pkg=gitlab-ai-provider ctx=200000 in=- out=64000 tools=true inputs=text,image,pdf variants= enabled=true cost=none settings={"workflowRef":"duo_workflow/A.1"}\n'
        b'model gitlab/duo-workflow-default name=Agent Platform (Default) pkg=gitlab-ai-provider ctx=200000 in=- out=64000 tools=true inputs=text,image,pdf variants= enabled=true cost=none settings={"workflowRef":"duo_workflow/pinned"}\n'
        b'instance https://cred https://env https://gitlab.com PRIVATE-TOKEN\n'
        b'body {"prompt":"hi","has_image":true,"tier":"balance"}\n'
        b'body2 {"prompt":"hi"}\n'
        b'picked model=gpt-9 expires=2000 toklen=4\n'
        b'decide-picked ok model=gpt-9 account=acct tier=- until=1700000 reroute=false tok=true\n'
        b"decide-tier-unavail error Copilot Auto tier 'balance' selected an unavailable model\n"
        b"decide-tier-none error Copilot Auto could not select tier 'balance'\n"
        b'decide-fallback ok model=gpt-9 account=acct tier=- until=1300000 reroute=false tok=false\n'
        b"tier_error Copilot Auto tier 'balance' is not enabled for this account -\n"
        b'usable true false\n'
        b'cached model=gpt-9 reroute=true header=Copilot-Session-Token other=-\n'
        b'rewrite https://generativelanguage.googleapis.com/v1beta/interactions:createPerUserQuota https://example.com/other\n'
        b'ua opencode/1.2.3-beta opencode/0.0.0 opencode/0.0.0\n'
        b'retry 19104 19104 0 durations 5h 18m 1h 0m 1m\n'
        b'burst 429 retry=10 msg=Google is limiting requests right now. Retrying shortly.\n'
        b"allowance 402 retry=- msg=You've reached your monthly Google AI Ultra allowance in third-party apps. It resets in 5h 18m. Switch to a Gemini API key (https://aistudio.google.com/apikey) or wait for it to reset. Learn more: https://ai.dev/connect\n"
        b"zero 402 retry=- msg=This model or feature isn't available on the Google AI Ultra plan. Switch to another Gemini model or use a Gemini API key.\n"
        b"region 402 retry=- msg=Gemini API access isn't available in your region. See https://ai.google.dev/gemini-api/docs/available-regions.\n"
        b"unsupported 402 retry=- msg=This model or feature isn't available on the Google AI Ultra plan. Switch to another Gemini model or use a Gemini API key.\n"
        b'scope none\n'
        b"ineligible 402 retry=- msg=Your Google account doesn't have an eligible Google AI Ultra plan. Upgrade to Google AI Ultra at https://ai.dev/ultra or use a Gemini API key.\n"
        b'other-status none\n'
        b'bad-body none\n'
        b'merge_settings {"a":1,"b":3,"c":4}\n'
    ),
    "ococ_free_models": (
        b'def opencode OpenCode https://opencode.ai/v2/docs/console/models/ env=OPENCODE_API_KEY plugin=opencode.provider.opencode methods=device:oauth:OpenCode account,-:key:API key (service account)\n'
        b'preferred big-pickle,deepseek-v4.1-flash-free,muse-spark-1.3-contributor-free\n'
        b'disable <none> -> false\n'
        b'disable 1 -> true\n'
        b'disable true -> true\n'
        b'disable TRUE -> true\n'
        b'disable yes -> false\n'
        b'disable 0 -> false\n'
        b'disable  -> false\n'
        b'decoded providers=3 models=10\n'
        b'model big-pickle free=true paid=false enabled=true status=active\n'
        b'model paid-1 free=false paid=true enabled=true status=active\n'
        b'model nocost-1 free=true paid=false enabled=true status=active\n'
        b'model deprecated-free free=true paid=false enabled=true status=deprecated\n'
        b'access none=signed-out-free key=has-key connected=has-key disable=free-disabled empty=signed-out-free\n'
        b'prepared activation=enabled apiKey=public models=newer-free,big-pickle,deepseek-v4.1-flash-free,muse-spark-1.3-contributor-free,paid-1(off),nocost-1,deprecated-free\n'
        b'with-key apiKey=- paid_enabled=true\n'
        b'disabled models=opencode/paid-1,opencode-go/go-paid,anthropic/claude-x\n'
        b'available signed-out opencode\n'
        b'free models opencode/big-pickle,opencode/deepseek-v4.1-flash-free,opencode/muse-spark-1.3-contributor-free,opencode/newer-free,opencode/nocost-1\n'
        b'default signed-out opencode/big-pickle\n'
        b'default paid-recent opencode/big-pickle\n'
        b'default with-key opencode/paid-1\n'
        b'default disable -\n'
        b'urls https://models.opencode.ai/experimental/v2.0/api.json?type=chat,decision,image,video,realtime,embedding,transcription,speech&include=openai-codex,openai-chatgpt https://mirror.example/experimental/v2.0/api.json?type=chat,decision,image,video,realtime,embedding,transcription,speech&include=openai-codex,openai-chatgpt https://mirror.example/api.json\n'
        b'fallback-default - ttl=300000 key=models-dev:v8:catalog meta=models-dev:v8:catalog:meta\n'
        b'request https://models.opencode.ai/experimental/v2.0/api.json?type=chat,decision,image,video,realtime,embedding,transcription,speech&include=openai-codex,openai-chatgpt headers=User-Agent=opencode/2.5.1,If-None-Match="abc123"\n'
        b'digest empty=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 abc=ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad long=44f8354494a5ba03ba1792a8d3e9c534c47a9181980fde7a3f44b06ef2ae7c7f\n'
        b'fetch 304 not-modified\n'
        b'fetch 500 error models.dev fetch failed with status 500\n'
        b'fetch empty empty\n'
        b'fetch bad error Expected string key at line 1 column 2\n'
        b'fetch ok updated providers=3 etag=e2 digest=7b5007333917e69560655412df7c3a70ebab6579655c36af6dfc726313ae1108\n'
        b'refresh fresh=false stale=true forced=true other-version=true none=true\n'
        b'revalidate etag=e2 forced=- none=-\n'
        b'apply not-modified refreshed=false catalog=10 entry_at=5000\n'
        b'apply empty refreshed=false catalog=10 entry_at=1000\n'
        b'apply identical refreshed=false catalog=10 entry_at=5000\n'
        b'apply changed refreshed=true catalog=0 entry_at=5000\n'
        b'populate truetruetruetruetrue -> file\n'
        b'populate falsetruetruetruetrue -> pending\n'
        b'populate falsefalsetruetruetrue -> cache\n'
        b'populate falsefalsefalsetruetrue -> bundled\n'
        b'populate falsefalsefalsefalsetrue -> fetch\n'
        b'populate falsefalsefalsefalsefalse -> empty\n'
    ),
    "ococ_provider_plugins": (
        b'plugins=23 ids=github-copilot,azure,cloudflare-ai-gateway,cloudflare-workers-ai,openrouter,xai,openai,digitalocean,claude-agent,gitlab,ollama,lmstudio,vllm,litellm,portkey,kong,bifrost,databricks,neon,modal,poe,sap-ai-core,snowflake-cortex\n'
        b'plugin opencode.provider.github.copilot provider=github-copilot integration=github-copilot discovery=- base=- keyhdr=- methods=oauth:device:Login with GitHub Copilot:env[]:form[]|env:-:-:env[COPILOT_GITHUB_TOKEN]:form[]\n'
        b'plugin opencode.provider.azure provider=azure integration=azure discovery=- base=- keyhdr=- methods=env:-:-:env[AZURE_API_KEY,AZURE_COGNITIVE_SERVICES_API_KEY]:form[]|key:-:API key:env[]:form[]|external:azure-cli:Microsoft Entra ID (Azure CLI):env[]:form[]\n'
        b'plugin opencode.provider.cloudflare.ai.gateway provider=cloudflare-ai-gateway integration=cloudflare-ai-gateway discovery=- base=- keyhdr=- methods=key:-:Gateway API token:env[]:form[accountId/Enter your Cloudflare Account ID/e.g. 1234567890abcdef1234567890abcdef/true,gatewayId/Enter your Cloudflare AI Gateway ID/e.g. my-gateway/true]\n'
        b'plugin opencode.provider.cloudflare.workers.ai provider=cloudflare-workers-ai integration=cloudflare-workers-ai discovery=- base=- keyhdr=- methods=env:-:-:env[CLOUDFLARE_API_KEY,CLOUDFLARE_WORKERS_AI_TOKEN,CLOUDFLARE_API_TOKEN]:form[]|key:-:API key:env[]:form[accountId/Enter your Cloudflare Account ID/e.g. 1234567890abcdef1234567890abcdef/true]\n'
        b'plugin opencode.provider.openrouter provider=openrouter integration=openrouter discovery=/models/user?output_modalities=all base=https://openrouter.ai/api/v1 keyhdr=- methods=env:-:-:env[OPENROUTER_API_KEY]:form[]|key:-:API key:env[]:form[]\n'
        b'plugin opencode.provider.xai provider=xai integration=xai discovery=- base=- keyhdr=- methods=oauth:device:SuperGrok Subscription:env[]:form[]|key:-:Manually enter API Key:env[]:form[]\n'
        b'plugin opencode.provider.chatgpt provider=openai integration=openai discovery=- base=- keyhdr=- methods=oauth:chatgpt-token-sharing:Sign in with ChatGPT:env[]:form[]|oauth:chatgpt-browser:Codex browser (legacy):env[]:form[]|oauth:chatgpt-headless:Codex device code (legacy):env[]:form[]\n'
        b'plugin opencode.provider.digitalocean provider=digitalocean integration=digitalocean discovery=- base=- keyhdr=- methods=oauth:browser:Login with DigitalOcean:env[]:form[]\n'
        b'plugin opencode.provider.claude-agent provider=claude-agent integration=claude-agent discovery=- base=- keyhdr=- methods=external:claude-login:Claude Agent:env[]:form[]\n'
        b'plugin opencode.provider.gitlab provider=gitlab integration=gitlab discovery=- base=- keyhdr=- methods=oauth:pkce:Login with GitLab (OAuth):env[]:form[]|env:-:-:env[GITLAB_TOKEN]:form[]\n'
        b'plugin opencode.provider.ollama provider=ollama integration=ollama discovery=/api/tags base=http://127.0.0.1:11434 keyhdr=- methods=key:-:API key:env[]:form[]\n'
        b'plugin opencode.provider.lmstudio provider=lmstudio integration=lmstudio discovery=/api/v1/models base=http://127.0.0.1:1234 keyhdr=- methods=key:-:API key:env[]:form[]\n'
        b'plugin opencode.provider.vllm provider=vllm integration=vllm discovery=/v1/models base=http://127.0.0.1:8000 keyhdr=- methods=key:-:API key:env[]:form[]\n'
        b'plugin opencode.provider.litellm provider=litellm integration=litellm discovery=/v1/models base=- keyhdr=- methods=oauth:browser:Sign in with LiteLLM:env[]:form[]|key:-:LiteLLM API key:env[]:form[]|env:-:-:env[LITELLM_API_KEY,LITELLM_PROXY_API_KEY]:form[]\n'
        b'plugin opencode.provider.portkey provider=portkey integration=portkey discovery=- base=https://api.portkey.ai keyhdr=x-portkey-api-key methods=key:-:Portkey API key:env[]:form[]|env:-:-:env[PORTKEY_API_KEY]:form[]\n'
        b'plugin opencode.provider.kong provider=kong integration=kong discovery=- base=- keyhdr=apikey methods=key:-:Kong API key:env[]:form[]|env:-:-:env[KONG_API_KEY]:form[]\n'
        b'plugin opencode.provider.bifrost provider=bifrost integration=bifrost discovery=- base=- keyhdr=x-bf-vk methods=key:-:Bifrost virtual key:env[]:form[]|env:-:-:env[BIFROST_API_KEY]:form[]\n'
        b'plugin opencode.provider.databricks provider=databricks integration=databricks discovery=- base=- keyhdr=- methods=env:-:-:env[DATABRICKS_TOKEN]:form[]\n'
        b'plugin opencode.provider.neon provider=neon integration=neon discovery=- base=- keyhdr=- methods=env:-:-:env[NEON_AI_GATEWAY_TOKEN]:form[]\n'
        b'plugin opencode.provider.modal provider=modal integration=modal discovery=- base=- keyhdr=- methods=env:-:-:env[MODAL_PROXY_TOKEN]:form[]|key:-:API key:env[]:form[]\n'
        b'plugin opencode.provider.poe provider=poe integration=poe discovery=- base=- keyhdr=- methods=oauth:browser:Login with Poe (browser):env[]:form[]\n'
        b'plugin opencode.provider.sap.ai.core provider=sap-ai-core integration=sap-ai-core discovery=- base=- keyhdr=- methods=env:-:-:env[AICORE_SERVICE_KEY]:form[]\n'
        b'plugin opencode.provider.snowflake.cortex provider=snowflake-cortex integration=snowflake-cortex discovery=- base=- keyhdr=- methods=key:-:Paste PAT or bearer token:env[]:form[]|env:-:-:env[SNOWFLAKE_CORTEX_TOKEN,SNOWFLAKE_CORTEX_PAT]:form[]|oauth:browser:Login with Snowflake (External Browser):env[]:form[]\n'
        b'find openrouter=true missing=true\n'
        b'env_names github-copilot=[COPILOT_GITHUB_TOKEN]\n'
        b'env_names azure=[AZURE_API_KEY,AZURE_COGNITIVE_SERVICES_API_KEY]\n'
        b'env_names cloudflare-workers-ai=[CLOUDFLARE_API_KEY,CLOUDFLARE_WORKERS_AI_TOKEN,CLOUDFLARE_API_TOKEN]\n'
        b'env_names openai=[]\n'
        b'env_names gitlab=[GITLAB_TOKEN]\n'
        b'env_names litellm=[LITELLM_API_KEY,LITELLM_PROXY_API_KEY]\n'
        b'env_names snowflake-cortex=[SNOWFLAKE_CORTEX_TOKEN,SNOWFLAKE_CORTEX_PAT]\n'
        b'env_names nope=[]\n'
        b'gateway "https://gw.example.com/v1/" suffix="/v1" -> https://gw.example.com\n'
        b'gateway "https://gw.example.com/v1?x=1#frag" suffix="/v1" -> https://gw.example.com\n'
        b'gateway "http://gw.example.com/api///" suffix="" -> http://gw.example.com/api\n'
        b'gateway "ftp://gw.example.com/v1" suffix="/v1" -> -\n'
        b'gateway "https://" suffix="" -> -\n'
        b'gateway "  https://gw.example.com/v1  " suffix="/v1" -> https://gw.example.com\n'
        b'gateway "https://gw.example.com" suffix="/v1" -> https://gw.example.com\n'
        b'gateway "example.com/v1" suffix="/v1" -> -\n'
        b'search self=portkey id=openai/gpt-5 catalogs=[openai,anthropic,google,xai,mistral,deepseek] candidates=[openai/gpt-5,gpt-5]\n'
        b'search self=portkey id=bedrock/claude-x catalogs=[amazon-bedrock,openai,anthropic,google,xai,mistral,deepseek] candidates=[bedrock/claude-x,claude-x]\n'
        b'search self=portkey id=gemini/gemini-2.5 catalogs=[google,openai,anthropic,xai,mistral,deepseek] candidates=[gemini/gemini-2.5,gemini-2.5]\n'
        b'search self=portkey id=@my-slug/gpt-5 catalogs=[openai,anthropic,google,xai,mistral,deepseek] candidates=[@my-slug/gpt-5,gpt-5]\n'
        b'search self=openai id=gpt-5 catalogs=[anthropic,google,xai,mistral,deepseek] candidates=[gpt-5,gpt-5]\n'
        b'search self=litellm id=vertex/gemini-2.5 catalogs=[google-vertex,openai,anthropic,google,xai,mistral,deepseek] candidates=[vertex/gemini-2.5,gemini-2.5]\n'
        b'search self=kong id=/leading catalogs=[openai,anthropic,google,xai,mistral,deepseek] candidates=[/leading,/leading]\n'
        b'ua=opencode/stable/2.5.1/cli aliases=bedrock>amazon-bedrock,fireworks>fireworks-ai,gemini>google,opencode-zen>opencode,vertex>google-vertex makers=openai,anthropic,google,xai,mistral,deepseek\n'
        b'copilot client=Ov23li8tweQw6odWQebz api=2026-08-01 userapi=2025-04-01 margin=3000 title=gpt-4o-mini\n'
        b'domain "github.com" -> github.com device=https://github.com/login/device/code token=https://github.com/login/oauth/access_token\n'
        b'domain "https://ghe.example.com/" -> ghe.example.com device=https://ghe.example.com/login/device/code token=https://ghe.example.com/login/oauth/access_token\n'
        b'domain "http://ghe.example.com//" -> ghe.example.com/ device=https://ghe.example.com//login/device/code token=https://ghe.example.com//login/oauth/access_token\n'
        b'user_url none=https://api.github.com/copilot_internal/user ent=https://api.ghe.example.com/copilot_internal/user base none=https://api.githubcopilot.com ent=https://copilot-api.ghe.example.com meta=https://api.example.com meta-blank=https://api.githubcopilot.com\n'
        b'entitlement chat=true signup=false -> -\n'
        b'entitlement chat=false signup=true -> This GitHub account is not signed up for GitHub Copilot. Sign up for Copilot Free at https://github.com/features/copilot/plans and connect again.\n'
        b'entitlement chat=false signup=false -> This GitHub account does not have GitHub Copilot access. It needs an active Copilot subscription or a seat assigned by an organization.\n'
        b'interaction compaction child=false -> conversation-compaction\n'
        b'interaction title child=true -> conversation-background\n'
        b'interaction chat child=true -> conversation-subagent\n'
        b'interaction chat child=false -> conversation-agent\n'
        b'copilot headers agent=true vision=true existing=false: Authorization=Bearer tok123;User-Agent=ua/1;Openai-Intent=conversation-edits;X-GitHub-Api-Version=2026-08-01;x-initiator=agent;Copilot-Vision-Request=true\n'
        b'copilot headers agent=false vision=false existing=false: Authorization=Bearer tok123;User-Agent=ua/1;Openai-Intent=conversation-edits;X-GitHub-Api-Version=2026-08-01;x-initiator=user\n'
        b'copilot headers agent=false vision=true existing=true: Authorization=Bearer tok123;User-Agent=ua/1;Openai-Intent=conversation-edits;X-GitHub-Api-Version=2026-08-01;Copilot-Vision-Request=true\n'
        b'azure scopes=https://cognitiveservices.azure.com/.default|https://ai.azure.com/.default|https://management.azure.com/.default url=https://management.azure.com resource=https://myres.openai.azure.com/openai cmd=account,get-access-token,--scope,https://ai.azure.com/.default,--output,json\n'
        b'azure name "abc-123" valid=true\n'
        b'azure name "-abc" valid=false\n'
        b'azure name "" valid=false\n'
        b'azure name "a_b" valid=false\n'
        b'azure name "9lives" valid=true\n'
        b'azure name "a b" valid=false\n'
        b'cf workers=https://api.cloudflare.com/client/v4/accounts/acct1/ai/v1 form-none=1 form-base=0 form-acct=0\n'
        b'cf gateway form base=- acct=- gw=- fields=[accountId,gatewayId]\n'
        b'cf gateway form base=- acct=a gw=- fields=[gatewayId]\n'
        b'cf gateway form base=- acct=- gw=g fields=[accountId]\n'
        b'cf gateway form base=https://x acct=- gw=- fields=[]\n'
        b'openrouter pkg=@opencode/ai/providers/openrouter base=https://openrouter.ai/api/v1 referer=HTTP-Referer=https://opencode.ai/;X-Title=opencode\n'
        b'or base - -> https://openrouter.ai/api/v1 models_url=https://openrouter.ai/api/v1/models/user?output_modalities=all\n'
        b'or base  -> https://openrouter.ai/api/v1 models_url=https://openrouter.ai/api/v1/models/user?output_modalities=all\n'
        b'or base    -> https://openrouter.ai/api/v1 models_url=https://openrouter.ai/api/v1/models/user?output_modalities=all\n'
        b'or base https://gw.example.com/v1?x=1 -> https://gw.example.com/v1 models_url=https://gw.example.com/v1/models/user?output_modalities=all\n'
        b'or base ftp://nope -> - models_url=-\n'
        b'or decode=[a/model,b/model] empty=[] filter=[b/model,c/model]\n'
        b'xai client=b1a00492-073a-47ea-816f-4c329264a828 issuer=https://auth.x.ai/oauth2 grant=urn:ietf:params:oauth:grant-type:device_code scope=openid profile email offline_access grok-cli:access api:access margin=3000 pos=5/60\n'
        b'chatgpt reg=dynamic_agent_client agent=OpenCode issuer=https://auth.openai.com token=https://auth.openai.com/api/accounts/oauth/token revoke=https://auth.openai.com/api/accounts/oauth/revoke resource=https://api.openai.com/v1 scope=chatgpt.tokens.use.direct hostkey=chatgpt-agent-host-id expkey=chatgpt-expired-clients\n'
        b'gitlab bundled=fd180700a8f9c5d5557aca231632dd0611a1135a3bb510a741d5a988a3394fa7 legacy=1d89f9fdb23ee96d4e603201f6861dab6e143c5c3c00469a018a2d94bdc03d4e host=gitlab.com scope=api redirect=http://127.0.0.1:8080/callback timeout=10 inst=https://gitlab.com inst-env=https://gitlab.example.com client=fd180700a8f9c5d5557aca231632dd0611a1135a3bb510a741d5a988a3394fa7 client-env=custom-id client-blank=fd180700a8f9c5d5557aca231632dd0611a1135a3bb510a741d5a988a3394fa7\n'
        b'snowflake client=LOCAL_APPLICATION acct=acct1 acct-blank=- issuer=https://acct1.snowflakecomputing.com base=https://acct1.snowflakecomputing.com/api/v2/cortex/v1 envtok=t envpat=p envnone=-\n'
        b'poe client=client_728290227fc048cc9262091a1ea197ea issuer=https://poe.com token=https://api.poe.com/token scope=apikey:create max=8640000000000000 refresh=Poe API key expired. Log in with Poe again.\n'
        b'poe authorize=https://poe.com/oauth/authorize?response_type=code&client_id=client_728290227fc048cc9262091a1ea197ea&redirect_uri=http://127.0.0.1:8080/cb&scope=apikey:create&code_challenge=chal&code_challenge_method=S256&state=st8\n'
        b'poe callback [state=wrong,code=abc] -> Invalid OAuth state cancelled=false\n'
        b'poe callback [state=st8,iss=https://evil.example,code=abc] -> Invalid OAuth issuer cancelled=false\n'
        b'poe callback [state=st8,error=access_denied] -> access_denied cancelled=true\n'
        b'poe callback [state=st8,error=server_error,error_description=boom st8 leaked] -> Poe authorization failed cancelled=false\n'
        b'poe callback [state=st8,error=server_error,error_description=plain boom] -> plain boom cancelled=false\n'
        b'poe callback [state=st8,code=abc] -> - cancelled=false\n'
        b'poe callback [state=st8] -> Missing authorization code cancelled=false\n'
        b'poe callback [state=st8,code=  ] -> Missing authorization code cancelled=false\n'
        b'poe expires - -> ok 8640000000000000\n'
        b'poe expires 60 -> ok 61000\n'
        b'poe expires 8640000000000 -> error Invalid Poe API key expiry\n'
        b'databricks base="https://${DATABRICKS_HOST}/serving" host="https://dbc.example.com///" -> https://dbc.example.com/serving\n'
        b'databricks base="https://fixed.example.com/serving" host="dbc.example.com" -> https://fixed.example.com/serving\n'
        b'databricks base="${DATABRICKS_HOST}/${DATABRICKS_HOST}" host="http://h.example.com/" -> h.example.com/h.example.com\n'
        b'databricks cache claude-sonnet -> anthropic\n'
        b'databricks cache CLAUDE-opus -> anthropic\n'
        b'databricks cache gpt-5 -> -\n'
        b'sap env=[AICORE_SERVICE_KEY,AICORE_DEPLOYMENT_ID,AICORE_RESOURCE_GROUP] factory=Package @scope/pkg provider factory export is not callable\n'
        b'local timeout=15 interval=30 pkg=@opencode/ai/providers/openai-compatible decision=@opencode/ai/providers/openai-compatible/decisions\n'
        b'local root [/v1,/api] "http://127.0.0.1:11434/v1/" -> http://127.0.0.1:11434\n'
        b'local root [/v1,/api] "http://127.0.0.1:11434/api" -> http://127.0.0.1:11434\n'
        b'local root [/api/v1,/v1] " http://127.0.0.1:1234/api/v1/// " -> http://127.0.0.1:1234\n'
        b'local root [/v1] "http://host/custom" -> http://host/custom\n'
        b'ollama origin=http://127.0.0.1:11434 suffixes=[/v1,/api]\n'
        b'ollama llama3:latest name=Llama 3 family=llama tools=true vision=true ctx=8192 decision=false\n'
        b'ollama qwen:latest name=qwen:latest family=qwen2 tools=false vision=false ctx=- decision=false\n'
        b'ollama empty=0\n'
        b'lmstudio origin=http://127.0.0.1:1234 suffixes=[/api/v1,/v1]\n'
        b'lmstudio alpha name=alpha family=- tools=false vision=true ctx=- decision=false\n'
        b'lmstudio judge name=judge family=- tools=false vision=false ctx=1024 decision=true\n'
        b'lmstudio zeta name=Zeta family=llama tools=true vision=true ctx=2048 decision=false\n'
        b'lmstudio empty=0\n'
        b'vllm origin=http://127.0.0.1:8000\n'
        b'vllm aaa name=aaa family=- tools=false vision=false ctx=- decision=false\n'
        b'vllm meta-llama name=meta-llama family=- tools=false vision=false ctx=32768 decision=false\n'
        b'vllm empty=0\n'
        b'gateway spec litellm key_env=[LITELLM_API_KEY,LITELLM_PROXY_API_KEY] base_env=[LITELLM_BASE_URL,LITELLM_PROXY_URL] keyhdr=- root=- markers=[] max_pages=-\n'
        b'gateway spec portkey key_env=[PORTKEY_API_KEY] base_env=[PORTKEY_BASE_URL] keyhdr=x-portkey-api-key root=https://api.portkey.ai markers=[embed,rerank,moderation,whisper,transcribe,tts,dall-e,image-gen] max_pages=50\n'
        b'gateway spec kong key_env=[KONG_API_KEY] base_env=[KONG_BASE_URL] keyhdr=apikey root=- markers=[] max_pages=-\n'
        b'gateway spec bifrost key_env=[BIFROST_API_KEY] base_env=[BIFROST_BASE_URL] keyhdr=x-bf-vk root=- markers=[embed,rerank,moderation,whisper,transcri,tts,dall-e,image,audio,realtime,speech,container] max_pages=20\n'
        b'is_chat portkey gpt-5 -> true\n'
        b'is_chat portkey text-embedding-3 -> false\n'
        b'is_chat portkey Whisper-1 -> false\n'
        b'is_chat bifrost claude-sonnet -> true\n'
        b'is_chat bifrost realtime-voice -> false\n'
        b'is_chat litellm anything-embed -> true\n'
        b'litellm mode chat -> true\n'
        b'litellm mode responses -> true\n'
        b'litellm mode embedding -> false\n'
        b'litellm mode Chat -> false\n'
        b'modal env=MODAL_PROXY_TOKEN key=modal:conn1:fp9:https://modal.example.com key-default=modal:env:MODAL_PROXY_TOKEN:fp9:https://modal.example.com\n'
        b'claude-agent claude-agent Claude Agent https://code.claude.com/docs/en/setup\n'
        b'attribution opencode.provider.kilo pkg=@opencode/ai/providers/openai-compatible base=https://api.kilo.ai/api/gateway headers=HTTP-Referer=https://opencode.ai/;X-Title=opencode wins=keys[] configured=false active=false\n'
        b'attribution opencode.provider.zenmux pkg=@opencode/ai/providers/openai-compatible base=https://zenmux.ai/api/v1 headers=HTTP-Referer=https://opencode.ai/;X-Title=opencode wins=all configured=false active=false\n'
        b'attribution opencode.provider.nvidia pkg=@opencode/ai/providers/openai-compatible base=https://integrate.api.nvidia.com/v1 headers=HTTP-Referer=https://opencode.ai/;X-Title=opencode;X-BILLING-INVOKE-ORIGIN=OpenCode wins=keys[X-BILLING-INVOKE-ORIGIN] configured=false active=false\n'
        b'attribution opencode.provider.cerebras pkg=@opencode/ai/providers/cerebras base=- headers=X-Cerebras-3rd-Party-Integration=opencode wins=keys[] configured=false active=false\n'
        b'attribution opencode.provider.llmgateway pkg=@opencode/ai/providers/openai-compatible base=https://api.llmgateway.io/v1 headers=HTTP-Referer=https://opencode.ai/;X-Title=opencode;X-Source=opencode wins=keys[] configured=true active=true\n'
        b'matches opencode.provider.kilo: kilo,other configured-kilo=kilo\n'
        b'matches opencode.provider.zenmux: zenmux configured-kilo=\n'
        b'matches opencode.provider.nvidia: nvidia configured-kilo=\n'
        b'matches opencode.provider.cerebras: cerebras configured-kilo=\n'
        b'matches opencode.provider.llmgateway:  configured-kilo=\n'
        b'apply opencode.provider.kilo -> kilo headers=HTTP-Referer=https://opencode.ai/;X-Custom=1;X-Title=opencode\n'
        b'apply opencode.provider.kilo -> zenmux headers=HTTP-Referer=https://user.example/;X-Title=mine\n'
        b'apply opencode.provider.kilo -> nvidia headers=X-BILLING-INVOKE-ORIGIN=UserApp\n'
        b'apply opencode.provider.kilo -> cerebras headers=-\n'
        b'apply opencode.provider.kilo -> llmgateway headers=-\n'
        b'apply opencode.provider.kilo -> other headers=HTTP-Referer=https://opencode.ai/;X-Title=opencode\n'
        b'apply opencode.provider.zenmux -> kilo headers=HTTP-Referer=https://user.example/;X-Custom=1\n'
        b'apply opencode.provider.zenmux -> zenmux headers=HTTP-Referer=https://user.example/;X-Title=mine\n'
        b'apply opencode.provider.zenmux -> nvidia headers=X-BILLING-INVOKE-ORIGIN=UserApp\n'
        b'apply opencode.provider.zenmux -> cerebras headers=-\n'
        b'apply opencode.provider.zenmux -> llmgateway headers=-\n'
        b'apply opencode.provider.zenmux -> other headers=-\n'
        b'apply opencode.provider.nvidia -> kilo headers=HTTP-Referer=https://user.example/;X-Custom=1\n'
        b'apply opencode.provider.nvidia -> zenmux headers=HTTP-Referer=https://user.example/;X-Title=mine\n'
        b'apply opencode.provider.nvidia -> nvidia headers=X-BILLING-INVOKE-ORIGIN=UserApp;HTTP-Referer=https://opencode.ai/;X-Title=opencode\n'
        b'apply opencode.provider.nvidia -> cerebras headers=-\n'
        b'apply opencode.provider.nvidia -> llmgateway headers=-\n'
        b'apply opencode.provider.nvidia -> other headers=-\n'
        b'apply opencode.provider.llmgateway -> kilo headers=HTTP-Referer=https://user.example/;X-Custom=1\n'
        b'apply opencode.provider.llmgateway -> zenmux headers=HTTP-Referer=https://user.example/;X-Title=mine\n'
        b'apply opencode.provider.llmgateway -> nvidia headers=X-BILLING-INVOKE-ORIGIN=UserApp\n'
        b'apply opencode.provider.llmgateway -> cerebras headers=-\n'
        b'apply opencode.provider.llmgateway -> llmgateway headers=-\n'
        b'apply opencode.provider.llmgateway -> other headers=-\n'
        b'stamp kilo user=HTTP-Referer=https://opencode.ai/;X-Title=opencode stamp zenmux user=HTTP-Referer=https://user.example/;X-Title=mine stamp nvidia none=HTTP-Referer=https://opencode.ai/;X-Title=opencode;X-BILLING-INVOKE-ORIGIN=OpenCode\n'
    ),
    "floats": (
        b"pi=3.1415926536\n"
        b"1234.567800 1234.57 1.234568e+03 1.234e-05\n"
        b"sqrt2=1.414214 floor=3.0 ceil=4.0\n"
        b"integral pi=3.141593\n"
        b"i64 mul=121932631112635269 div=121932631112 rem=635269\n"
        b"i64 shift=1099511627776 neg=-121932631112635269\n"
        b"i32 wrap=-2094967296\n"
        b"int_of_float=9 float_of_int=7.0\n"
    ),
    "ococ_provider3_wire": (
        b'mj null -> null\n'
        b'mj true -> true\n'
        b'mj -42 -> -42\n'
        b'mj 2.5 -> 2.5\n'
        b'mj 1e+06 -> 1e+06\n'
        b'mj "hi \\"x\\"" -> "hi \\"x\\""\n'
        b'mj [1,"a",null] -> [1,"a",null]\n'
        b'mj {"type":"object","properties":{"n":{"type":"integer"}},"required":["n"]} -> {"type":"object","properties":{"n":{"type":"integer"}},"required":["n"]}\n'
        b'jm null -> null\n'
        b'jm true -> true\n'
        b'jm 17 -> 17\n'
        b'jm -3 -> -3\n'
        b'jm 1.25 -> 1.25\n'
        b'jm 1e3 -> 1000\n'
        b'jm "s" -> "s"\n'
        b'jm [1,"a",null] -> [1,"a",null]\n'
        b'jm {"a":[true,{"b":2.5}]} -> {"a":[true,{"b":2.5}]}\n'
        b'dedupe=alpha={"v":3},beta={"v":4},gamma={}\n'
        b'dedupe empty=0\n'
        b'sanitizer none=-\n'
        b'sanitizer empty=-\n'
        b'sanitizer top=strict\n'
        b'sanitizer compat=compat\n'
        b'sanitizer compat-nonstring=top\n'
        b'sanitizer array=-\n'
        b'project plain: search={"type":"object"} | plain={"type":"object"}\n'
        b'project san: search={"type":"object"} | plain={"type":"object"}\n'
        b'project proto: search={"type":"object"} | plain={"type":"object"}\n'
        b'append tools_array tools -> {"model":"m","tools":[{"type":"function","name":"f"},{"type":"web_search"},{"type":"code_interpreter"}]}\n'
        b'append tools_array notools -> {"model":"m","tools":[{"type":"web_search"},{"type":"code_interpreter"}]}\n'
        b'append tools_array badtools -> {"tools":[{"type":"web_search"},{"type":"code_interpreter"}]}\n'
        b'append tools_array bedrock -> {"toolConfig":{"tools":[{"toolSpec":{"name":"f"}}],"toolChoice":{"auto":{}}},"tools":[{"type":"web_search"},{"type":"code_interpreter"}]}\n'
        b'append tools_array bedrock-bare -> {"model":"m","tools":[{"type":"web_search"},{"type":"code_interpreter"}]}\n'
        b'append tools_array nonobject -> []\n'
        b'append tools_array empty -> {"model":"m","tools":[{"type":"function","name":"f"}]}\n'
        b'append gemini tools -> {"model":"m","tools":[{"type":"function","name":"f"},{"type":"web_search"},{"type":"code_interpreter"}]}\n'
        b'append gemini notools -> {"model":"m","tools":[{"type":"web_search"},{"type":"code_interpreter"}]}\n'
        b'append gemini badtools -> {"tools":[{"type":"web_search"},{"type":"code_interpreter"}]}\n'
        b'append gemini bedrock -> {"toolConfig":{"tools":[{"toolSpec":{"name":"f"}}],"toolChoice":{"auto":{}}},"tools":[{"type":"web_search"},{"type":"code_interpreter"}]}\n'
        b'append gemini bedrock-bare -> {"model":"m","tools":[{"type":"web_search"},{"type":"code_interpreter"}]}\n'
        b'append gemini nonobject -> []\n'
        b'append gemini empty -> {"model":"m","tools":[{"type":"function","name":"f"}]}\n'
        b'append bedrock tools -> {"model":"m","tools":[{"type":"function","name":"f"}],"toolConfig":{"tools":[{"type":"web_search"},{"type":"code_interpreter"}]}}\n'
        b'append bedrock notools -> {"model":"m","toolConfig":{"tools":[{"type":"web_search"},{"type":"code_interpreter"}]}}\n'
        b'append bedrock badtools -> {"tools":"x","toolConfig":{"tools":[{"type":"web_search"},{"type":"code_interpreter"}]}}\n'
        b'append bedrock bedrock -> {"toolConfig":{"toolChoice":{"auto":{}},"tools":[{"toolSpec":{"name":"f"}},{"type":"web_search"},{"type":"code_interpreter"}]}}\n'
        b'append bedrock bedrock-bare -> {"model":"m","toolConfig":{"tools":[{"type":"web_search"},{"type":"code_interpreter"}]}}\n'
        b'append bedrock nonobject -> []\n'
        b'append bedrock empty -> {"model":"m","tools":[{"type":"function","name":"f"}]}\n'
        b'efforts=none,minimal,low,medium,high,xhigh,max\n'
        b'variant -/openai=some-none\n'
        b'variant default/anthropic=some-none\n'
        b'variant persistent/openai=some:disabled\n'
        b'variant persistent/anthropic=none\n'
        b'variant high/openai=some:high\n'
        b'variant none/openai=some:none\n'
        b'variant max/x=some:max\n'
        b'variant turbo/openai=none\n'
        b'variant /openai=none\n'
        b'markers=high<-low,max<-high\n'
        b'marker single=high<-low\n'
        b'plan empty keep=false frozen=high\n'
        b'plan openai-gpt6 keep=true frozen=low\n'
        b'plan openai-gpt5 keep=false frozen=high\n'
        b'plan openai-disagree keep=false frozen=max\n'
        b'plan openai-pro keep=false frozen=high\n'
        b'plan openai-override keep=true frozen=low\n'
        b'plan other keep=false frozen=high\n'
        b'plan wrapped-off keep=false frozen=high\n'
        b'plan wrapped-on keep=true frozen=low\n'
        b'plan anthropic keep=true frozen=-\n'
        b'plan anthropic-old keep=false frozen=high\n'
        b'plan mantle keep=true frozen=-\n'
        b'native none cm=[] mode=- ctx=- deadline=- requested=false\n'
        b'native settings cm=[1000,-,-] mode=pro ctx=all_turns deadline=- requested=false\n'
        b'native overlay-wins cm=[5] mode=standard ctx=- deadline=2026-01-01 requested=true\n'
        b'native persistent-bare cm=[] mode=- ctx=- deadline=- requested=true\n'
        b'native cm-nonarray cm=[] mode=- ctx=- deadline=- requested=false\n'
        b'body_mode none=-\n'
        b'body_mode pro=pro\n'
        b'body_mode nonstring=-\n'
        b'body_mode bare=-\n'
        b'hosted_decl none=[]\n'
        b'hosted_decl settings-hosted=[{"type":"web_search"}]\n'
        b'hosted_decl overlay-hosted=[{"type":"from_overlay"}]\n'
        b'hosted_decl tools-filter=[{"type":"web_search"}|{"name":"notype"}]\n'
        b'hosted_decl overlay-empty-falls-back=[{"type":"from_settings"}]\n'
        b'strip none=-\n'
        b'strip mixed={"tools":[{"type":"function","name":"f"}],"keep":1}\n'
        b'strip tools-nonarray={"tools":"x"}\n'
        b'strip nonobject=[]\n'
        b'hosted_of openai=[{"type":"web_search"}]\n'
        b'hosted_of missing=FAIL:Alibaba Responses does not support provider-native tool search\n'
        b'hosted_of nonobject=FAIL:OpenAI Responses does not support provider-native tool bad\n'
        b'hosted_tn {"type":"web_search","name":"ws"} type=web_search name=ws\n'
        b'hosted_tn {"name":"only"} type=- name=only\n'
        b'hosted_tn {"type":3} type=- name=-\n'
        b'hosted_tn "x" type=- name=-\n'
        b'anthropic_server web_search_20250305=true\n'
        b'anthropic_server code_execution_20250522=true\n'
        b'anthropic_server web_search=false\n'
        b'anthropic_server web_search_2025030=false\n'
        b'anthropic_server web_search_2025030x=false\n'
        b'anthropic_server _20250305=false\n'
        b'anthropic_server =false\n'
        b'validate responses #0 {"type":"web_search"}\n'
        b'validate responses #1 {"type":"web_extractor"}\n'
        b'validate responses #2 {"type":"image_generation"}\n'
        b'validate responses #3 {"type":"web_search_20250305","name":"web_search"}\n'
        b'validate responses #4 {"type":"web_search_20250305"}\n'
        b'validate responses #5 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate responses #6 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate responses #7 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate responses #8 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate responses #9 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate responses #10 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate open_responses #0 {"type":"web_search"}\n'
        b'validate open_responses #1 {"type":"web_extractor"}\n'
        b'validate open_responses #2 {"type":"image_generation"}\n'
        b'validate open_responses #3 {"type":"web_search_20250305","name":"web_search"}\n'
        b'validate open_responses #4 {"type":"web_search_20250305"}\n'
        b'validate open_responses #5 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate open_responses #6 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate open_responses #7 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate open_responses #8 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate open_responses #9 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate open_responses #10 FAIL:OpenAI Responses hosted tool requires a type\n'
        b'validate alibaba #0 {"type":"web_search"}\n'
        b'validate alibaba #1 {"type":"web_extractor"}\n'
        b'validate alibaba #2 FAIL:Alibaba Responses does not support provider-native tool image_generation\n'
        b'validate alibaba #3 FAIL:Alibaba Responses does not support provider-native tool web_search_20250305\n'
        b'validate alibaba #4 FAIL:Alibaba Responses does not support provider-native tool web_search_20250305\n'
        b'validate alibaba #5 FAIL:Alibaba Responses hosted tool requires a type\n'
        b'validate alibaba #6 FAIL:Alibaba Responses hosted tool requires a type\n'
        b'validate alibaba #7 FAIL:Alibaba Responses hosted tool requires a type\n'
        b'validate alibaba #8 FAIL:Alibaba Responses hosted tool requires a type\n'
        b'validate alibaba #9 FAIL:Alibaba Responses hosted tool requires a type\n'
        b'validate alibaba #10 FAIL:Alibaba Responses hosted tool requires a type\n'
        b'validate meta_responses #0 {"type":"web_search"}\n'
        b'validate meta_responses #1 FAIL:Meta Responses does not support provider-native tool web_extractor\n'
        b'validate meta_responses #2 {"type":"image_generation"}\n'
        b'validate meta_responses #3 FAIL:Meta Responses does not support provider-native tool web_search_20250305\n'
        b'validate meta_responses #4 FAIL:Meta Responses does not support provider-native tool web_search_20250305\n'
        b'validate meta_responses #5 FAIL:Meta Responses hosted tool requires a type\n'
        b'validate meta_responses #6 FAIL:Meta Responses hosted tool requires a type\n'
        b'validate meta_responses #7 FAIL:Meta Responses hosted tool requires a type\n'
        b'validate meta_responses #8 FAIL:Meta Responses hosted tool requires a type\n'
        b'validate meta_responses #9 FAIL:Meta Responses hosted tool requires a type\n'
        b'validate meta_responses #10 FAIL:Meta Responses hosted tool requires a type\n'
        b'validate meta_messages #0 {"type":"web_search"}\n'
        b'validate meta_messages #1 FAIL:Meta Messages does not support provider-native tool web_extractor\n'
        b'validate meta_messages #2 FAIL:Meta Messages does not support provider-native tool image_generation\n'
        b'validate meta_messages #3 FAIL:Meta Messages does not support provider-native tool web_search_20250305\n'
        b'validate meta_messages #4 FAIL:Meta Messages does not support provider-native tool web_search_20250305\n'
        b'validate meta_messages #5 FAIL:Meta Messages hosted tool requires a type\n'
        b'validate meta_messages #6 FAIL:Meta Messages hosted tool requires a type\n'
        b'validate meta_messages #7 FAIL:Meta Messages hosted tool requires a type\n'
        b'validate meta_messages #8 FAIL:Meta Messages hosted tool requires a type\n'
        b'validate meta_messages #9 FAIL:Meta Messages hosted tool requires a type\n'
        b'validate meta_messages #10 FAIL:Meta Messages hosted tool requires a type\n'
        b'validate anthropic #0 FAIL:Anthropic Messages does not support provider-native tool web_search\n'
        b'validate anthropic #1 FAIL:Anthropic Messages does not support provider-native tool web_extractor\n'
        b'validate anthropic #2 FAIL:Anthropic Messages does not support provider-native tool image_generation\n'
        b'validate anthropic #3 {"type":"web_search_20250305","name":"web_search"}\n'
        b'validate anthropic #4 FAIL:Anthropic Messages does not support provider-native tool web_search_20250305\n'
        b'validate anthropic #5 FAIL:Anthropic Messages hosted tool requires a type\n'
        b'validate anthropic #6 FAIL:Anthropic Messages hosted tool requires a type\n'
        b'validate anthropic #7 FAIL:Anthropic Messages hosted tool requires a type\n'
        b'validate anthropic #8 FAIL:Anthropic Messages hosted tool requires a type\n'
        b'validate anthropic #9 FAIL:Anthropic Messages hosted tool requires a type\n'
        b'validate anthropic #10 FAIL:Anthropic Messages hosted tool requires a type\n'
        b'validate gemini #0 FAIL:Gemini does not support provider-native tool declarations without a hosted tool key\n'
        b'validate gemini #1 FAIL:Gemini does not support provider-native tool declarations without a hosted tool key\n'
        b'validate gemini #2 FAIL:Gemini does not support provider-native tool declarations without a hosted tool key\n'
        b'validate gemini #3 FAIL:Gemini does not support provider-native tool declarations without a hosted tool key\n'
        b'validate gemini #4 FAIL:Gemini does not support provider-native tool declarations without a hosted tool key\n'
        b'validate gemini #5 {"googleSearch":{}}\n'
        b'validate gemini #6 {"codeExecution":{}}\n'
        b'validate gemini #7 FAIL:Gemini does not support provider-native tool declarations without a hosted tool key\n'
        b'validate gemini #8 FAIL:Gemini does not support provider-native tool declarations without a hosted tool key\n'
        b'validate gemini #9 FAIL:Gemini does not support provider-native tool declarations without a hosted tool key\n'
        b'validate gemini #10 FAIL:Gemini does not support provider-native tool declarations without a hosted tool key\n'
        b'validate bedrock #0 FAIL:Bedrock Converse hosted tools must be toolSpec or systemTool entries\n'
        b'validate bedrock #1 FAIL:Bedrock Converse hosted tools must be toolSpec or systemTool entries\n'
        b'validate bedrock #2 FAIL:Bedrock Converse hosted tools must be toolSpec or systemTool entries\n'
        b'validate bedrock #3 FAIL:Bedrock Converse hosted tools must be toolSpec or systemTool entries\n'
        b'validate bedrock #4 FAIL:Bedrock Converse hosted tools must be toolSpec or systemTool entries\n'
        b'validate bedrock #5 FAIL:Bedrock Converse hosted tools must be toolSpec or systemTool entries\n'
        b'validate bedrock #6 FAIL:Bedrock Converse hosted tools must be toolSpec or systemTool entries\n'
        b'validate bedrock #7 {"toolSpec":{"name":"f"}}\n'
        b'validate bedrock #8 {"systemTool":{"name":"nova_grounding"}}\n'
        b'validate bedrock #9 FAIL:Bedrock Converse hosted tools must be toolSpec or systemTool entries\n'
        b'validate bedrock #10 FAIL:Bedrock Converse hosted tools must be toolSpec or systemTool entries\n'
        b'validate chat #0 FAIL:OpenAI Chat does not support provider-native tool web_search\n'
        b'validate chat #1 FAIL:OpenAI Chat does not support provider-native tool web_extractor\n'
        b'validate chat #2 FAIL:OpenAI Chat does not support provider-native tool image_generation\n'
        b'validate chat #3 FAIL:OpenAI Chat does not support provider-native tool web_search\n'
        b'validate chat #4 FAIL:OpenAI Chat does not support provider-native tool web_search_20250305\n'
        b'validate chat #5 FAIL:OpenAI Chat does not support provider-native tool \n'
        b'validate chat #6 FAIL:OpenAI Chat does not support provider-native tool \n'
        b'validate chat #7 FAIL:OpenAI Chat does not support provider-native tool \n'
        b'validate chat #8 FAIL:OpenAI Chat does not support provider-native tool \n'
        b'validate chat #9 FAIL:OpenAI Chat does not support provider-native tool mystery\n'
        b'validate chat #10 FAIL:OpenAI Chat does not support provider-native tool \n'
        b'validate mistral #0 FAIL:Mistral Chat does not support provider-native tool web_search\n'
        b'validate mistral #1 FAIL:Mistral Chat does not support provider-native tool web_extractor\n'
        b'validate mistral #2 FAIL:Mistral Chat does not support provider-native tool image_generation\n'
        b'validate mistral #3 FAIL:Mistral Chat does not support provider-native tool web_search\n'
        b'validate mistral #4 FAIL:Mistral Chat does not support provider-native tool web_search_20250305\n'
        b'validate mistral #5 FAIL:Mistral Chat does not support provider-native tool \n'
        b'validate mistral #6 FAIL:Mistral Chat does not support provider-native tool \n'
        b'validate mistral #7 FAIL:Mistral Chat does not support provider-native tool \n'
        b'validate mistral #8 FAIL:Mistral Chat does not support provider-native tool \n'
        b'validate mistral #9 FAIL:Mistral Chat does not support provider-native tool mystery\n'
        b'validate mistral #10 FAIL:Mistral Chat does not support provider-native tool \n'
        b'validate cohere #0 FAIL:Cohere Chat does not support provider-defined tools\n'
        b'validate cohere #1 FAIL:Cohere Chat does not support provider-defined tools\n'
        b'validate cohere #2 FAIL:Cohere Chat does not support provider-defined tools\n'
        b'validate cohere #3 FAIL:Cohere Chat does not support provider-defined tools\n'
        b'validate cohere #4 FAIL:Cohere Chat does not support provider-defined tools\n'
        b'validate cohere #5 FAIL:Cohere Chat does not support provider-defined tools\n'
        b'validate cohere #6 FAIL:Cohere Chat does not support provider-defined tools\n'
        b'validate cohere #7 FAIL:Cohere Chat does not support provider-defined tools\n'
        b'validate cohere #8 FAIL:Cohere Chat does not support provider-defined tools\n'
        b'validate cohere #9 FAIL:Cohere Chat does not support provider-defined tools\n'
        b'validate cohere #10 FAIL:Cohere Chat does not support provider-defined tools\n'
        b'namespace={"type":"namespace","name":"files","description":"Tools in the files namespace.","tools":[{"type":"function","name":"read","parameters":{"type":"object","properties":{"path":{"type":"string"}}}},{"type":"function","name":"deep","parameters":{"type":"object"}},{"type":"function","name":"bare","parameters":{"type":"object"}},"stray"]}\n'
        b'namespace described={"type":"namespace","name":"ns","description":"Custom.","tools":[]}\n'
        b'namespace no-tools=FAIL:OpenAI Responses namespace tool ns requires a tools array\n'
        b'namespace nonobject="x"\n'
        b'effort_override catalog-true=true\n'
        b'effort_override catalog-false=false\n'
        b'effort_override settings-true=true\n'
        b'effort_override settings-false=false\n'
        b'effort_override settings-nonbool=-\n'
        b'effort_override none=-\n'
    ),
    "ococ_catalog_fetch": (
        b'event models-dev.refreshed {}\n'
        b'defaults source=https://models.opencode.ai file=- fetch=true snapshot=true curl=curl timeout=10 retries=2 base_ms=200 bundled_len=785264\n'
        b'b64 "" ->  -> \n'
        b'b64 "f" -> Zg== -> f\n'
        b'b64 "fo" -> Zm8= -> fo\n'
        b'b64 "foo" -> Zm9v -> foo\n'
        b'b64 "foob" -> Zm9vYg== -> foob\n'
        b'b64 "fooba" -> Zm9vYmE= -> fooba\n'
        b'b64 "foobar" -> Zm9vYmFy -> foobar\n'
        b'b64 "hello world!" -> aGVsbG8gd29ybGQh -> hello world!\n'
        b'b64 binary -> AAEC/f7/ len=6\n'
        b'b64dec "Zg==" -> f\n'
        b'b64dec "Zm8=" -> fo\n'
        b'b64dec "Zm9v" -> foo\n'
        b'b64dec " Zm9v\\n" -> foo\n'
        b'b64dec "Zm9v\\nYmFy" -> foobar\n'
        b'b64dec "  Zm9v  \\n  YmFy " -> foobar\n'
        b'b64dec "Zg" -> -\n'
        b'b64dec "Zg=" -> -\n'
        b'b64dec "Z!==" -> -\n'
        b'b64dec "====" -> -\n'
        b'b64dec "Zm9*" -> -\n'
        b'b64dec "" -> \n'
        b'b64dec "YWI= YWI=" -> -\n'
        b'kvfile "models-dev:v8:catalog" -> models-dev_v8_catalog.json\n'
        b'kvfile "a/b c:d" -> a_b_c_d.json\n'
        b'kvfile "ok-1.2_3" -> ok-1.2_3.json\n'
        b'kvfile "" -> .json\n'
        b'keys default=models-dev:v8:catalog meta=models-dev:v8:catalog:meta custom=models-dev:v8:catalog:2e62380fa5131d5346414f27d8524bc7db238b9f path=/cache/a_b.json\n'
        b'http simple status=200 headers=etag="abc";content-type=application/json body="{\\"a\\":1}"\n'
        b'http redirect status=304 headers=etag="z" body=""\n'
        b'http noend none\n'
        b'http empty none\n'
        b'http badstatus status=0 headers=x-a=1 body="body"\n'
        b'http headers status=404 headers=x-spaced=v;etag="q" body="missing"\n'
        b'http lfonly none\n'
        b'bundled_json {"raw":"raw!"} -> none\n'
        b'bundled_json {"rawGzipBase64":"Zg=="} -> none\n'
        b'bundled_json {"base":"BASE","dateCosts":[]} -> compiled:BASE:[]\n'
        b'bundled_of {"base":"B","dateCosts":[]} -> compiled:B\n'
        b'bundled_of {"base":"B"} -> none\n'
        b'bundled_of {"dateCosts":[]} -> none\n'
        b'bundled_of {"base":3,"dateCosts":[]} -> none\n'
        b'bundled_of [] -> none\n'
        b'decode raw -> 1:acme(m1+m2)\n'
        b'decode raw bad -> none\n'
        b'decode raw empty-obj -> 0:\n'
        b'decode gzip badb64 -> none\n'
        b'decode compiled badbase -> none\n'
        b'decode_compiled bad -> none\n'
        b'shape fixture=true empty=true\n'
        b'ensure_dir exists=true\n'
        b'kv missing=-\n'
        b'kv set=true get=hello kv\n'
        b'kv overwrite=true get=second\n'
        b'kv removed=-\n'
        b'evict_old plain=- v7meta=- current=current\n'
        b'evict_cache current=-\n'
        b'meta empty=none entry empty=none load empty=none\n'
        b'load invalid=none evicted=-\n'
        b'load file-mode=none\n'
        b'write_meta memory=true stored=2000\n'
        b'refresh fresh=skipped\n'
        b'read_file -> 1:acme(m1+m2)\n'
        b'read_file missing -> none\n'
        b'read_file bad -> none\n'
        b'snapshot -> 1:acme(m1+m2) again -> 1:acme(m1+m2)\n'
        b'snapshot disabled -> none none -> none\n'
        b'pending empty -> none\n'
        b'pending -> 1:acme(m1+m2) again -> none\n'
        b'populate empty -> 0:\n'
        b'populate bundled -> 1:acme(m1+m2)\n'
        b'populate file -> 1:acme(m1+m2)\n'
        b'populate file-missing-bundled -> 1:acme(m1+m2)\n'
        b'populate pending -> 1:acme(m1+m2)\n'
        b'get first -> 1:acme(m1+m2)\n'
        b'get cached -> 1:acme(m1+m2)\n'
        b'get after-invalidate -> 1:acme(m1+m2)\n'
        b'release pending=false bundled_cache=false\n'
    ),
    "ococ_connect": (
        b'options opencode,openai,anthropic,google,alpha,mcp-srv,zeta\n'
        b'options-go-cred opencode,opencode-go,zeta\n'
        b'visible opencode,openai,anthropic,google,alpha,zeta\n'
        b'visible-mcp mcp-srv visible-none \n'
        b'members anthropic,claude-agent summary-empty= summary-cred=lbl summary-env=$FOO summary-many=3 connections\n'
        b'choices anthropic:browser:Browser login,claude-agent:claude-login:Claude Agent,anthropic:key:API key\n'
        b'row opencode title=OpenCode search=opencode desc=- footer=- warn=false cat=Popular dis=false check=false act=select\n'
        b'row openai title=OpenAI search=openai desc=- footer=Sign in required \xe2\x86\x92 warn=true cat=Popular dis=false check=false act=manage\n'
        b'row anthropic title=Anthropic search=anthropic claude-agent Claude Agent desc=- footer=3 connections warn=false cat=Popular dis=false check=true act=manage\n'
        b'row google title=Google search=google desc=- footer=Sign in required \xe2\x86\x92 warn=true cat=Popular dis=false check=false act=select\n'
        b'row alpha title=Alpha search=alpha desc=- footer=- warn=false cat=Services dis=false check=false act=select\n'
        b'row zeta title=Zeta search=zeta desc=Environment only footer=$ZETA_KEY warn=false cat=Services dis=true check=true act=select\n'
        b'auto anthropic=manage opencode=select zeta=select\n'
        b'dialog title=Connect an integration options=5\n'
        b'account anthropic/c1 label=work identity=me@x active=true status=false\n'
        b'account anthropic/c2 label=home identity=- active=false status=false\n'
        b'account claude-agent/c3 label=agent-acct identity=- active=true status=false\n'
        b'sorted c3,c2,c1 adding=false adding-noidentity=true adding-nochoices=false\n'
        b'select url=url:https://x/auth reconnect=reconnect:anthropic active=already activate=activate:a4\n'
        b'confirm identity=Press ctrl+d again to sign out of me@x plain=Press ctrl+d again to confirm rename-hidden add=true id=true plain=false delete-hidden add=true row=false rename-label=new name/- toast-id=Signed out of me@x everywhere toast-plain=Disconnected Anthropic keys=ctrl+r/ctrl+d/tab titles=remove account/delete/Add account\n'
        b'accounts-dialog title=Anthropic options=c3=agent-acct,c2=home,c1=work selected=0\n'
        b'accounts-dialog2 options=add=Add account,c3=agent-acct selected=0\n'
        b'method-dialog title=Connect Anthropic options=anthropic:browser=Browser login;claude-agent:claude-login=Claude Agent;anthropic:key=API key\n'
        b'open key=key oauth=oauth command=command external=external env=key key-title=Custom key/Connect Anthropic/Connect Anthropic key-submit=-/sk-1 select-title=Connect Anthropic\n'
        b'poll pending=again complete=connected failed=toast:boom expired-oauth=toast:Authorization expired expired-cmd=toast:Authentication expired err-retry=again err-expired=toast:nf err-other=toast:bad interval=500 texts=Starting authorization\xe2\x80\xa6|Waiting for authorization\xe2\x80\xa6|Starting command\xe2\x80\xa6|Waiting for command to finish\xe2\x80\xa6|Connecting\xe2\x80\xa6|Copied to clipboard|Could not open the browser. Copy the URL and continue manually.\n'
        b'oauth-code "Enter code R283-GOUEO now" -> R283-GOUEO copy=R283-GOUEO title=copy code\n'
        b'oauth-code "code ABCD-EFGH." -> ABCD-EFGH copy=ABCD-EFGH title=copy code\n'
        b'oauth-code "no code here" -> - copy=https://x/device title=copy link\n'
        b'oauth-code "lower abcd-efgh" -> - copy=https://x/device title=copy link\n'
        b'oauth-code "ABC-12345" -> - copy=https://x/device title=copy link\n'
        b'oauth-code "ZZZZ-99999x" -> ZZZZ-99999 copy=ZZZZ-99999 title=copy code\n'
        b"keys open-new=return open-old=o copy=c placeholders=API key/Authorization code/Redirect URL paste-waiting=Waiting for authorization\xe2\x80\xa6 Press enter to open the link. If the browser can't reach this machine, paste the URL it was redirected to. paste-empty=open paste-url=complete:https://x/cb?code=1 code-submit=-/123456\n"
        b'link-rows w=120 https://example.com/short\n'
        b'link-rows w=40 https://example.com/some/long/ | path/to/device?code=ABCD-EFGH&ne\n'
        b'link-rows w=24 https:// | example.com/aaaa\n'
        b'form-plan enterprise=ask:deploymentType,ask:enterpriseUrl,default:server,ask:ext github=ask:deploymentType,default:server,ask:ext empty=ask:deploymentType,default:server,ask:ext\n'
        b'boolean-options default-false=No,Yes default-true=Yes,No default-none=Yes,No\n'
        b'validate req-none -> Answer required\n'
        b'validate opt-none -> -\n'
        b'validate req-empty -> Answer required\n'
        b'validate req-multi-empty -> Select at least one option\n'
        b'validate minlen -> Must be at least 3 characters\n'
        b'validate maxlen -> Must be at most 2 characters\n'
        b'validate pattern-ok -> -\n'
        b'validate pattern-bad -> Must match pattern: ^[a-z]+$\n'
        b'validate pattern-invalid -> Invalid pattern: ([\n'
        b'validate email-bad -> Expected an email address\n'
        b'validate email-ok -> -\n'
        b'validate uri-bad -> Expected a URL\n'
        b'validate uri-ok -> -\n'
        b'validate date-bad -> Expected a date (YYYY-MM-DD)\n'
        b'validate date-ok -> -\n'
        b'validate dt-bad -> Expected a date and time\n'
        b'validate dt-ok -> -\n'
        b'validate option-bad -> Select an available option\n'
        b'validate option-custom -> -\n'
        b'validate text-type -> Expected text\n'
        b'validate num-type -> Expected a number\n'
        b'validate int-frac -> Expected an integer\n'
        b'validate num-min -> Must be at least 2.5\n'
        b'validate num-max -> Must be at most 2.5\n'
        b'validate num-ok -> -\n'
        b'validate bool-type -> Expected yes or no\n'
        b'validate bool-ok -> -\n'
        b'validate multi-min -> Select at least 2\n'
        b'validate multi-max -> Select at most 1\n'
        b'validate multi-option -> Select only available options\n'
        b'validate multi-type -> Expected selections\n'
        b'validate external -> -\n'
        b'initial text text=hi custom= selected=0 multi=\n'
        b'initial number text=42 custom= selected=0 multi=\n'
        b'initial bool text=true custom= selected=0 multi=\n'
        b'initial bool-false text=false custom= selected=0 multi=\n'
        b'initial none text= custom= selected=0 multi=\n'
        b'initial choice text=b custom= selected=1 multi=\n'
        b'initial choice-custom text=zz custom=zz selected=1 multi=\n'
        b'initial choice-nocustom text=zz custom= selected=0 multi=\n'
        b'initial multi text= custom= selected=0 multi=a,b\n'
        b'form-titles Skip/Type your own answer/Continue open=Open link/Open link again finished=I finished enabled=true/false\n'
        b'toast new=Connected Anthropic as work prefixed=Connected Anthropic none=Connected Anthropic existing=Connected Anthropic sync=integration,model,provider\n'
        b'has-connected conn=true model=true deprecated=false opencode-only=false unknown=false suggested=true/false\n'
        b'normalize "https://opencode.ai/console" -> ok:https://opencode.ai/console\n'
        b'normalize "https://opencode.ai/console///" -> ok:https://opencode.ai/console\n'
        b'normalize "http://localhost:4000/" -> ok:http://localhost:4000\n'
        b'normalize "ftp://x.co" -> err:Invalid OpenCode server URL: expected HTTP(S)\n'
        b'normalize "not-a-url" -> err:Invalid OpenCode server URL: Invalid URL\n'
        b'normalize "https:///path" -> err:Invalid OpenCode server URL: Invalid URL\n'
        b'normalize "https://x.co/a/b/" -> ok:https://x.co/a/b\n'
        b'console-server default=https://opencode.ai/console meta=https://custom.co/console legacy=https://opencode.ai/console legacy-path=https://opencode.ai/console/foo legacy-prefix=https://console.opencode.ai.evil.co\n'
        b'console-headers plain=authorization=Bearer tok org=authorization=Bearer tok,x-org-id=org1 sso=Sign in with SSO again to use Acme sso-none=Sign in with SSO again to use your OpenCode Console organization signed-out=Reconnect OpenCode Console to continue\n'
        b'device-code-req https://opencode.ai/console/auth/device/code {"client_id":"opencode-cli","supports_org_scope":true}\n'
        b'instructions Enter code: ABCD-EFGH verification abs=ok:https://opencode.ai/device?code=ABCD rel=ok:https://opencode.ai/console/device?code=ABCD bad=ok:https://opencode.ai/console/ftp://x.co/device\n'
        b'device-poll token interval=5000\n'
        b'device-poll pending interval=5000\n'
        b'device-poll slow interval=10000\n'
        b'device-poll failed:Device authorization failed: access_denied interval=5000\n'
        b'device-token-req https://s.co/auth/device/token {"grant_type":"urn:ietf:params:oauth:grant-type:device_code","device_code":"dc1","client_id":"opencode-cli"}\n'
        b'refresh-req https://s.co/auth/device/token {"grant_type":"refresh_token","refresh_token":"rt1","client_id":"opencode-cli"}\n'
        b'revoke-req https://s.co/auth/oauth/revoke token=rt1,token_type_hint=refresh_token,client_id=opencode-cli timeout=5000 poll=300000 jitter=60000\n'
        b'choose-org scoped=ok:o2/Beta missing=err:OpenCode organization not found: nope first=ok:o1/Alpha none=ok:none\n'
        b'credential-meta server="https://s.co",accountID="acc1",email="me@x",orgID="o1",orgName="Alpha" label=Alpha personal=server="https://s.co",accountID="a",email="e" label-none=-\n'
        b'refresh-meta same=server="https://s.co",accountID="acc1",email="me@x",orgID="o1",orgName="Alpha" changed=server="https://s.co",accountID="acc1",email="me@x",orgID="o9",orgName="o9" none=server="https://s.co",accountID="acc1",email="me@x",orgID="o1",orgName="Alpha"\n'
        b'console-urls config=https://s.co/api/v2/config user=https://s.co/api/user orgs=https://s.co/api/orgs lists-header=x-opencode-instructions-skills env=OPENCODE_API_KEY ids=opencode/device/opencode-cli labels=OpenCode account/API key (service account)\n'
        b'oauth-form github-copilot/device -> deploymentType:string!,enterpriseUrl:string!\n'
        b'oauth-form gitlab/pkce -> instanceUrl:string="https://gitlab.com"\n'
        b'oauth-form snowflake-cortex/key -> account:string!\n'
        b'oauth-form snowflake-cortex/browser -> account:string!,role:string\n'
        b'oauth-form litellm/browser -> baseURL:string!\n'
        b'oauth-form anthropic/browser -> none\n'
        b'builtins count=25 first=opencode,google-ai-plan,github-copilot,azure,cloudflare-ai-gateway,cloudflare-workers-ai\n'
        b'builtin opencode name=OpenCode methods=device:OpenCode account,key:API key (service account),env:env connections=1\n'
        b'builtin google-ai-plan name=Google AI Ultra plan methods=google:Sign in with Google (AI Ultra) connections=0\n'
        b'builtin github-copilot name=github-copilot methods=device:Login with GitHub Copilot,env:env connections=0\n'
        b'builtin gitlab name=gitlab methods=pkce:Login with GitLab (OAuth),env:env connections=0\n'
        b'builtin litellm name=litellm methods=browser:Sign in with LiteLLM,key:LiteLLM API key,env:env connections=0\n'
        b'builtin snowflake-cortex name=snowflake-cortex methods=key:Paste PAT or bearer token,env:env,browser:Login with Snowflake (External Browser) connections=0\n'
        b'labels plan=google-ai-plan/Google AI Ultra plan/google/Sign in with Google (AI Ultra) google=Gemini API key/Gemini API key chatgpt=chatgpt-token-sharing/Sign in with ChatGPT claude=Claude Agent/claude-login/Claude Agent dialog=Connect an integration/No integrations available/No integrations found/Sign in required \xe2\x86\x92/Environment only\n'
    ),
    "ococ_artifact_provider": (
        b'empty default=- prompts=true desc=-\n'
        b'providers console,local default=console get-console=console-name get-missing=-\n'
        b'prompts default=console others=local\n'
        b'desc:\n'
        b'Publish a new artifact to the default artifact provider or a named override.\n'
        b'Default provider (console [static; private]): Console prompt.\n'
        b'Other active providers (pass provider to override): local [static; team].\n'
        b'Without artifact.json, every file is served as is. With it, only the assets folder is public: {"assets": "dist", "spa": true, "server": "server.js", "bindings": [{"name": "DB", "kind": "sqlite" | "kv" | "blob", "migrations": ["migrations"]}], "crons": [{"schedule": "0 * * * *", "path": "/tasks/hourly"}]}. Every key is optional, but name assets, server, or both, and keep them, migrations and artifact.json apart. A provider refuses what its capabilities lack.\n'
        b'default ghost-fallback=console\n'
        b'after-remove providers=local default_id=ghost\n'
        b'after-remove-default providers=0 default_id=-\n'
        b'slug "Hello World" -> hello-world\n'
        b'slug "  --Weird__Name--  " -> weird-name\n'
        b'slug "a---b" -> a-b\n'
        b'slug "123 Go!" -> 123-go\n'
        b'slug "!!!" -> -\n'
        b'slug "" -> -\n'
        b'slug "Caf\\195\\169 Menu" -> caf-menu\n'
        b'slug "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" -> xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\n'
        b'slug "yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy zzz" -> yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy\n'
        b'slug "MiXeD CaSe 42" -> mixed-case-42\n'
        b'workspace none -> err:OpenCode Console is not connected\n'
        b'workspace external -> err:OpenCode Console is not connected\n'
        b'workspace key-plain -> ok:console:key-e8a748561801\n'
        b'workspace key-org -> ok:console:org_9\n'
        b'workspace key-org-nonstring -> ok:console:key-e8a748561801\n'
        b'workspace oauth-account -> ok:console:account-acc7\n'
        b"workspace oauth-bare -> err:OpenCode Console's sign-in names no workspace\n"
        b'workspace oauth-org-server -> ok:console:https::org_9\n'
        b'workspace key-server-path -> ok:console:http::org_1\n'
        b'workspace key-server-noscheme -> ok:console:plainhost:org_2\n'
        b'consts header=x-opencode-artifacts id=console\n'
        b'problem "{\\"message\\":\\"boom\\",\\"owner\\":\\"amy\\"}" -> message=boom owner=amy\n'
        b'problem "{\\"message\\":\\"only\\"}" -> message=only owner=-\n'
        b'problem "{\\"owner\\":\\"bob\\"}" -> message=- owner=bob\n'
        b'problem "{\\"message\\":3,\\"owner\\":true}" -> message=- owner=-\n'
        b'problem "not json" -> message=- owner=-\n'
        b'problem "{}" -> message=- owner=-\n'
        b'send get-200 -> ok:BODY\n'
        b'send post-201 -> ok:made\n'
        b'send delete-404 -> ok:{}\n'
        b'send get-404 -> err:OpenCode Console has no artifact named my-page\n'
        b'send put-404 -> err:Artifacts are off for this OpenCode Console workspace\n'
        b'send post-500-msg -> err:kaput\n'
        b'send post-409-owner -> err:amy already shared an OpenCode Console artifact named my-page; give this one another title\n'
        b'send post-500-bare -> err:OpenCode Console answered 500\n'
        b'send transport-err -> err:net down\n'
        b'publish -> ok:https://console.example/my-page\n'
        b'publish calls:\n'
        b'  POST /api/artifacts/prepare body={"slug":"my-page","files":[{"path":"index.html","sha256":"e7fbb6fbbf4ce294913eb62b53ff03a7546649cfdc0d824d9e3a2b4541502f7f","bytes":11},{"path":"app.js","sha256":"5694d08a2e53ffcae0c3103e5ad6f6076abd960eb1f8a56577040bc1028f702b","bytes":4},{"path":"copy.js","sha256":"5694d08a2e53ffcae0c3103e5ad6f6076abd960eb1f8a56577040bc1028f702b","bytes":4}]}\n'
        b'  PUT /api/artifacts/blobs/e7fbb6fbbf4ce294913eb62b53ff03a7546649cfdc0d824d9e3a2b4541502f7f body=<h1>hi</h1>\n'
        b'  PUT /api/artifacts/blobs/5694d08a2e53ffcae0c3103e5ad6f6076abd960eb1f8a56577040bc1028f702b body=code\n'
        b'  PUT /api/artifacts/my-page body={"title":"My Page!","files":[{"path":"index.html","sha256":"e7fbb6fbbf4ce294913eb62b53ff03a7546649cfdc0d824d9e3a2b4541502f7f"},{"path":"app.js","sha256":"5694d08a2e53ffcae0c3103e5ad6f6076abd960eb1f8a56577040bc1028f702b"},{"path":"copy.js","sha256":"5694d08a2e53ffcae0c3103e5ad6f6076abd960eb1f8a56577040bc1028f702b"}],"sessionID":"ses_1"}\n'
        b'publish-replace-md -> ok:https://console.example/my-page\n'
        b'publish-replace calls:\n'
        b'  POST /api/artifacts/prepare body={"slug":"doc","files":[],"replace":true}\n'
        b'  PUT /api/artifacts/doc body={"title":"tttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttttt","files":[],"replace":true}\n'
        b'publish-bad-entry -> err:OpenCode Console opens artifacts at index.html or index.md, not main.html\n'
        b'publish-no-url -> err:OpenCode Console returned no artifact URL\n'
        b'publish-bad-json -> err:OpenCode Console returned an invalid response\n'
        b"provider id=console name=OpenCode Console caps=static auds=private default_aud=private prompt=Artifacts are private pages the workspace's members open and comment on inside OpenCode Console. Each needs an index.html or index.md at its root. Comments wake this session.\n"
        b'provider destination -> ok:console:org_9\n'
        b'provider create -> ok:url=https://console.example/p stored=hello-console-world-123xyz\n'
        b'create calls:\n'
        b'  POST /api/artifacts/prepare body={"slug":"hello-console-world-123xyz","files":[{"path":"index.html","sha256":"e7fbb6fbbf4ce294913eb62b53ff03a7546649cfdc0d824d9e3a2b4541502f7f","bytes":11},{"path":"app.js","sha256":"5694d08a2e53ffcae0c3103e5ad6f6076abd960eb1f8a56577040bc1028f702b","bytes":4},{"path":"copy.js","sha256":"5694d08a2e53ffcae0c3103e5ad6f6076abd960eb1f8a56577040bc1028f702b","bytes":4}]}\n'
        b'  PUT /api/artifacts/hello-console-world-123xyz body={"title":"Hello Console World","files":[{"path":"index.html","sha256":"e7fbb6fbbf4ce294913eb62b53ff03a7546649cfdc0d824d9e3a2b4541502f7f"},{"path":"app.js","sha256":"5694d08a2e53ffcae0c3103e5ad6f6076abd960eb1f8a56577040bc1028f702b"},{"path":"copy.js","sha256":"5694d08a2e53ffcae0c3103e5ad6f6076abd960eb1f8a56577040bc1028f702b"}],"sessionID":"ses_9"}\n'
        b'provider create-bad-title -> ok:url=https://console.example/p stored=artifact-id42\n'
        b'provider update -> ok:url=https://console.example/p\n'
        b'update calls:\n'
        b'  POST /api/artifacts/prepare body={"slug":"hello-console-world-123xyz","files":[],"replace":true}\n'
        b'  PUT /api/artifacts/hello-console-world-123xyz body={"title":"My Page!","files":[],"replace":true}\n'
        b'provider update-missing -> err:No OpenCode Console artifact for ghost\n'
        b"provider prompt-nowakes=Artifacts are private pages the workspace's members open and comment on inside OpenCode Console. Each needs an index.html or index.md at its root.\n"
        b'provider read -> index.html=<h1>hi</h1>;app.js=blob-bytes\n'
        b'read calls:\n'
        b'  GET /api/artifacts/hello-console-world-123xyz/files\n'
        b'  GET /api/artifacts/hello-console-world-123xyz/blobs/abc123?revision=7\n'
        b'provider read-missing -> err:No OpenCode Console artifact for ghost\n'
        b'provider delete -> ok stored=-\n'
        b'delete calls:\n'
        b'  DELETE /api/artifacts/hello-console-world-123xyz\n'
        b'provider delete-again -> err:No OpenCode Console artifact for art_ABC123xyz\n'
    ),
}


def run(cmd, timeout=60, cwd=None):
    env = dict(os.environ)
    env["JS_SA_MARKER"] = "hello42"
    env.pop("JS_SA_ABSENT", None)
    env.pop("JS_SA_NEW", None)
    try:
        p = subprocess.run(
            cmd,
            capture_output=True,
            timeout=timeout,
            cwd=cwd,
            env=env,
            stdin=subprocess.DEVNULL,
        )
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired as e:
        return None, e.stdout or b"", (e.stderr or b"") + b"<timeout>"


def classify(name, expected, interp, js):
    i_rc, i_out, i_err = interp
    j_rc, j_out, j_err = js
    if i_rc == 0 and j_rc == 0 and i_out == expected and j_out == expected:
        return "PASS"
    interp_gap = (
        (i_rc == 233 and b"PANIC: code=105" in i_out + i_err)
        or (i_rc == 1 and b"store base is not a pointer" in i_out + i_err)
        # 0.1.35-frontend samples start through the thread
        # bootstrap; the sunny-js interpreter has no sa_thr_*
        # surface yet (bear side), JS side must still pass exact.
        or (
            i_rc == 1
            and b"unknown extern 'sa_thr_" in i_out + i_err
        )
    )
    js_gap = j_rc == 1 and b"sa-js: out of memory" in j_err
    if interp_gap and j_rc == 0 and j_out == expected:
        return "JS-PASS-INTERP-GAP"
    if interp_gap and js_gap:
        return "KNOWN-GAP"
    return "FAIL"


def main():
    sa = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("SA_BIN")
    if not sa or not os.path.isfile(sa):
        print("usage: SA_BIN=<ocaml-sci main.exe> run_diff.py", file=sys.stderr)
        return 2
    failures = 0
    with tempfile.TemporaryDirectory(prefix="js-sa-diff-") as tmp:
        for name, expected in sorted(SAMPLES.items()):
            src = os.path.join(HERE, name + ".sa")
            c_rc, c_out, c_err = run([sa, "check", src])
            # Each side gets its own fresh cwd (basename js-sa-cwd,
            # which unix_env prints) so file_io writes never leak
            # between sides or runs.
            interp_cwd = os.path.join(tmp, name + "-interp", "js-sa-cwd")
            node_cwd = os.path.join(tmp, name + "-node", "js-sa-cwd")
            os.makedirs(interp_cwd)
            os.makedirs(node_cwd)
            interp = run([sa, "run", src, "one", "two"], cwd=interp_cwd)
            mjs = os.path.join(tmp, name + ".mjs")
            b_rc, b_out, b_err = run([sa, "build-js", src, "-o", mjs])
            js = (
                run(["node", mjs, "one", "two"], timeout=30, cwd=node_cwd)
                if b_rc == 0
                else (b_rc, b_out, b_err)
            )
            verdict = classify(name, expected, interp, js)
            if c_rc != 0 or b_rc != 0:
                verdict = "FAIL"
            if verdict == "FAIL":
                failures += 1
            print(
                f"{name}: {verdict} check_rc={c_rc} interp_rc={interp[0]} "
                f"buildjs_rc={b_rc} node_rc={js[0]} "
                f"interp_stdout={len(interp[1])}B node_stdout={len(js[1])}B "
                f"expected={len(expected)}B"
            )
            if verdict == "FAIL":
                print("  interp out/err:", (interp[1] + interp[2])[:300])
                print("  node out/err:", (js[1] + js[2])[:300])
    print(f"{len(SAMPLES) - failures}/{len(SAMPLES)} samples PASS-or-recorded-gap")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
