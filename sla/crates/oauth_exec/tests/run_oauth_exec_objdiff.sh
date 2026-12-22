#!/usr/bin/env bash
# oauth_exec object-mode differential. The oracle drives the
# real lib/oauth_exec.ml over real lib/json.ml +
# lib/credential.ml + lib/provider_plugins.ml +
# lib/oauth_page.ml + lib/oauth_refresh.ml, with stub host
# faces (message/models_catalog/mcp_remote/auth_login/
# connect/http_engine)
# byte-mirroring the SLA OeHost scripts. Loopback listener,
# command spawn and openssl run_capture are real in the
# oracle; the SLA side scripts the same callback requests /
# command steps / process outcomes. Printed ports, DPoP
# proofs/keys and callback page bodies are normalized
# identically on both sides. ORACLE_ONLY=1 stops after the
# oracle leg; SKIP_NATIVE=1 stops after oracle + dump-sa +
# JS. Native leg written, pending bear SA rerun by xiaomao
# (WIP, not PASS). P2 face161 second volume
# convergence: oe_set in place + direct readers;
# dump-sa 381140 -> 341365 lines (-10.4%), oracle
# 813 sha 13c16f58 x2, JS segmented union 813/813
# 0 diff (whole jitless prefix 287/813 at runner
# timeout, face13 caliber); GAPS P2-oauth_exec-2. P2 face233 third
# convergence (scheme A, baseline relay 83247, probe relay 83265):
# local slim OeValue/OeField + local JSONC parser/render/exact
# float bits chain/esc replace JsonT/JsonTField/jsonm_parse/
# jsonm_to_string/json_find/json_as_string/json_t_clone/
# jsone_parse_number_bits/jsong_esc, json @import deleted (no
# external SLA consumers); widening direct-scan accessors
# measured worse (+949 lines) and was reverted, probe is final;
# dump-sa 341365 -> 246110 lines (12487993 -> 8947471 B,
# -27.9%), AGGCPY lines 31854 -> 20195, over5000 0 -> 0 peak
# oe_google_refresh_loop 3554 unchanged, oracle 813 sha
# 13c16f58 double-run identical, JS whole jitless prefix
# 236/813 0 diff + seven-segment JIT union 813/813 0 diff
# (face161 caliber, disclosed); GAPS P2-oauth_exec-3; native
# pending xiaomao bear SA rerun after face232, WIP not PASS.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/oauth_exec"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face233-oauth_exec}"
# Tool locations are machine-specific: env override wins, the
# defaults probe the known layouts (tui_input lesson: do not
# hard-code one machine's toolchain/ocaml-sci paths).
if [ -z "${HOME_TC:-}" ]; then
  for cand in "$HOME/workspace/toolchain-ocaml-4.14.1/root/usr" \
              "$HOME/workspace/toolchain/root/usr"; do
    if [ -x "$cand/bin/ocamlc.opt" ]; then HOME_TC="$cand"; break; fi
  done
  HOME_TC="${HOME_TC:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr}"
fi
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
probe_tool() { # $1 = path under _build/default, $2 = fallback
  for root in "$HOME/workspace/ocaml-sci-merge" \
              "$HOME/workspace/ocaml-sci-js" \
              "$REPO_ROOT/../ocaml-sci-merge" \
              "$HOME/workspace/ocaml-sci" \
              "$REPO_ROOT/../ocaml-sci"; do
    if [ -x "$root/_build/default/$1" ]; then
      echo "$root/_build/default/$1"; return
    fi
  done
  echo "$2"
}
TEST_SLA="${TEST_SLA:-$(probe_tool test/test_sla.exe \
  "$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe")}"
SA="${SA:-$(probe_tool bin/main.exe \
  "$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe")}"
if [ -z "${OCAMLLIB:-}" ]; then
  ocaml_lib="$(dirname "$(dirname "$OCAMLC")")/lib/ocaml"
  if [ -d "$ocaml_lib" ]; then OCAMLLIB="$ocaml_lib";
  else OCAMLLIB="$HOME_TC/lib/ocaml"; fi
fi
export OCAMLLIB
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
missing=0
for tool in "OCAMLC:$OCAMLC" "OCAMLRUN:$OCAMLRUN" "TEST_SLA:$TEST_SLA"; do
  if [ ! -x "${tool#*:}" ]; then
    echo "MISSING TOOL ${tool%%:*}: ${tool#*:} (set ${tool%%:*} or HOME_TC)"
    missing=1
  fi
done
[ "$missing" -eq 0 ] || exit 1
if [ ! -x "$SA" ]; then
  echo "WARNING SA not found: $SA (set SA; native leg will fail)"
fi
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/credential.ml" \
   "$REPO_ROOT/lib/provider_plugins.ml" \
   "$REPO_ROOT/lib/oauth_page.ml" \
   "$REPO_ROOT/lib/oauth_refresh.ml" \
   "$REPO_ROOT/lib/oauth_exec.ml" "$WORK/"
cp "$CRATE/tests/message_stub.ml" "$WORK/message.ml"
cp "$CRATE/tests/models_catalog_stub.ml" "$WORK/models_catalog.ml"
cp "$CRATE/tests/mcp_remote_stub.ml" "$WORK/mcp_remote.ml"
cp "$CRATE/tests/auth_login_stub.ml" "$WORK/auth_login.ml"
cp "$CRATE/tests/connect_stub.ml" "$WORK/connect.ml"
cp "$CRATE/tests/http_engine_stub.ml" "$WORK/http_engine.ml"
cp "$CRATE/tests/oauth_exec_oracle.ml" "$WORK/"
timeout 180 "$OCAMLC" -thread -custom -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/message.ml" "$WORK/models_catalog.ml" \
  "$WORK/credential.ml" \
  "$WORK/provider_plugins.ml" "$WORK/oauth_page.ml" \
  "$WORK/mcp_remote.ml" "$WORK/auth_login.ml" \
  "$WORK/connect.ml" "$WORK/http_engine.ml" \
  "$WORK/oauth_refresh.ml" "$WORK/oauth_exec.ml" \
  "$WORK/oauth_exec_oracle.ml" \
  > "$EVIDENCE/oauth_exec_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/oauth_exec_oracle_build.log"; exit 1; }
# Oracle twice: byte-identical check (fixed ports must be
# free; ephemeral ports are normalized in printed output).
timeout 180 "$WORK/oracle" \
  > "$EVIDENCE/oauth_exec_ocaml.txt" \
  2> "$EVIDENCE/oauth_exec_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/oauth_exec_oracle_err.log"; exit 1; }
timeout 180 "$WORK/oracle" \
  > "$EVIDENCE/oauth_exec_ocaml2.txt" \
  2> "$EVIDENCE/oauth_exec_oracle_err2.log" \
  || { echo "ORACLE RUN 2 FAILED"; tail -5 "$EVIDENCE/oauth_exec_oracle_err2.log"; exit 1; }
if ! diff -q "$EVIDENCE/oauth_exec_ocaml.txt" \
     "$EVIDENCE/oauth_exec_ocaml2.txt" > /dev/null; then
  echo "FAIL oracle not byte-identical across two runs"
  diff -u "$EVIDENCE/oauth_exec_ocaml.txt" \
    "$EVIDENCE/oauth_exec_ocaml2.txt" | head -60
  exit 1
fi
step "oracle lines: $(wc -l < "$EVIDENCE/oauth_exec_ocaml.txt") (byte-identical x2)"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
# Keep the dumped unit in
# EVIDENCE, not the mktemp dir (/tmp tmpfs is small).
timeout 180 "$TEST_SLA" --dump-sa "$CRATE/tests/oauth_exec_harness.sla" \
  > "$EVIDENCE/oauth_exec_unit.sa" 2> "$EVIDENCE/oauth_exec_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/oauth_exec_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/oauth_exec_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
# build-js at the default fn-size guard 5000 (AD5 split
# round, no raise); unlimited stack on this unit size
# (plain run stack-overflows).
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error ${FN_SIZE:-5000} \
  build-js "$EVIDENCE/oauth_exec_unit.sa" \
  -o "$EVIDENCE/oauth_exec_harness.mjs") \
  2> "$EVIDENCE/oauth_exec_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/oauth_exec_buildjs.err"; exit 1; }
# A nonzero node rc with 0 diff is warned, not hidden
# (see sla/GAPS.md AD4-oauth_exec-4).
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/oauth_exec_harness.mjs" \
  > "$EVIDENCE/oauth_exec_js.txt" \
  2> "$EVIDENCE/oauth_exec_js.err"
js_rc=$?
if [ "$js_rc" -ne 0 ]; then
  echo "WARNING node rc=$js_rc after printing $(wc -l < "$EVIDENCE/oauth_exec_js.txt") lines"
fi
if diff -u "$EVIDENCE/oauth_exec_ocaml.txt" \
     "$EVIDENCE/oauth_exec_js.txt" \
     > "$EVIDENCE/oauth_exec_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/oauth_exec_js.txt") lines, 0 diff"
else
  echo "FAIL oauth_exec JS differential"
  head -60 "$EVIDENCE/oauth_exec_js_diff.txt"
  exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi

# ---- native leg: written, pending bear SA rerun (WIP) ----
# Default fn-size guard 5000 (see sla/GAPS.md
# AD4-oauth_exec-3); SA must point at bear SA for native leg.
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
python3 - "$EVIDENCE/oauth_exec_unit.sa" "$WORK/runtime.sa" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
externs, seen = [], set()
for line in src.splitlines():
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen: seen.add(name); externs.append(line)
m = re.search(r"@main\(\)\s*->\s*(\w+)", src)
sig = m.group(1) if m else "void"
out = ["// generated: runtime externs + main real signature (73097)",
       f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 180 "$SA" --fn-size-error ${FN_SIZE:-5000} build-asm \
    "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" \
    2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object (8 chunks, jobs 4)"
# Split the dumped unit into 8 function chunks (consts
# renamed per chunk, cross-chunk calls as @extern) and
# batch-build them; semantics unchanged (pty precedent).
mkdir -p "$WORK/chunks" "$WORK/chunkout"
python3 - "$EVIDENCE/oauth_exec_unit.sa" "$WORK/chunks" 8 <<'PYEOF'
import re, sys, os
src_path, outdir, nchunks = sys.argv[1], sys.argv[2], int(sys.argv[3])
lines = open(src_path).read().splitlines()
consts, externs, funcs = [], [], []
cur = None
for line in lines:
    if line.startswith('@const '):
        consts.append(line); cur = None
    elif line.startswith('@extern '):
        externs.append(line); cur = None
    elif line.startswith('@') and '(' in line:
        name = line[1:line.index('(')]
        cur = [name, line, [line]]
        funcs.append(cur)
    elif cur is not None:
        cur[2].append(line)
chunks = [[] for _ in range(nchunks)]
sizes = [0]*nchunks
for f in sorted(funcs, key=lambda f: -len(f[2])):
    i = min(range(nchunks), key=lambda k: sizes[k])
    chunks[i].append(f); sizes[i] += len(f[2])
all_names = {f[0]: f[1] for f in funcs}
os.makedirs(outdir, exist_ok=True)
for ci, chunk in enumerate(chunks):
    local = {f[0] for f in chunk}
    out = ['// generated by ocaml-sci sla frontend unit 7 (sla -> sa)']
    for c in consts:
        out.append(re.sub(r'SLA_STR_(\d+)', r'SLA_STR_C%d_\1' % ci, c))
    out.append('')
    out.extend(externs)
    for name, sig in all_names.items():
        if name not in local:
            ext = '@extern ' + sig[1:]
            if ext.endswith(':'): ext = ext[:-1]
            out.append(ext)
    for name, sig, body in chunk:
        for line in body:
            out.append(re.sub(r'SLA_STR_(\d+)', r'SLA_STR_C%d_\1' % ci, line))
    open(os.path.join(outdir, 'chunk%d.sa' % ci), 'w').write('\n'.join(out)+'\n')
PYEOF
SA_NO_INLINE=1 timeout 3600 "$SA" --fn-size-error ${FN_SIZE:-5000} build-asm \
  "$WORK/chunks/chunk0.sa" "$WORK/chunks/chunk1.sa" \
  "$WORK/chunks/chunk2.sa" "$WORK/chunks/chunk3.sa" \
  "$WORK/chunks/chunk4.sa" "$WORK/chunks/chunk5.sa" \
  "$WORK/chunks/chunk6.sa" "$WORK/chunks/chunk7.sa" \
  --object --jobs 4 --out-dir "$WORK/chunkout" \
  2> "$EVIDENCE/oauth_exec_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/oauth_exec_build.err"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  as -o "$WORK/chunkout/chunk$i.o" "$WORK/chunkout/chunk$i.s" \
    || { echo "ASSEMBLE FAILED chunk$i"; exit 1; }
done
ld -o "$WORK/unit.bin" "$WORK/chunkout"/chunk*.o "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 180 "$WORK/unit.bin" \
  > "$EVIDENCE/oauth_exec_sla.txt" 2> "$EVIDENCE/oauth_exec_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/oauth_exec_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/oauth_exec_sla.txt")"

if diff -u "$EVIDENCE/oauth_exec_ocaml.txt" "$EVIDENCE/oauth_exec_sla.txt" \
     > "$EVIDENCE/oauth_exec_diff.txt"; then
  echo "PASS oauth_exec object-mode differential: $(wc -l < "$EVIDENCE/oauth_exec_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/oauth_exec_verdict.txt"
else
  echo "FAIL oauth_exec object-mode differential" \
    | tee "$EVIDENCE/oauth_exec_verdict.txt"
  head -60 "$EVIDENCE/oauth_exec_diff.txt"
  exit 1
fi
step "done"
