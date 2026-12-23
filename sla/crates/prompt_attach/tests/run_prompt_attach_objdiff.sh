#!/usr/bin/env bash
# P2 face241 third convergence (scheme A, recon
# relay 83708, xiaomao DM 83706/83712, baseline
# relay 83714, probe relay 83717): local slim
# PaValue/PaField + JSONC parser/as_string
# (face225 block renamed pav_*) replacing the
# json crate JsonT/JsonTField/jsonm_parse/
# json_as_string, the only json-crate uses in
# src+harness (render/find/float-bits no real
# use, not carried); json @import deleted,
# message Json public surface unchanged, no
# external SLA @import consumers. Widening:
# dead pav_clone_* chain dropped (-3736).
# dump-sa 211572 -> 99589 lines (7540428 ->
# 3525188 B, -52.9%), probe 103325 (-51.2%),
# AGGCPY 20403 -> 7371, over5000 0 -> 0 peak
# ms_json_deepcopy 3866 unchanged no raise,
# oracle 365 sha cfea4c78 double-run identical,
# JS jitless 365/365 0 diff byte-identical to
# before. GAPS P2-prompt_attach-3; native
# pending xiaomao bear SA rerun after face240,
# WIP not PASS.
# prompt_attach object-mode differential. The oracle drives the
# P2 face172 second volume convergence: history/Message
# JSON builders as text entry tables, direct first-match
# field readers, wide carriers by reference, packed mime
# table, clipboard argv key strings; dump-sa 235665 ->
# 211807 lines (8413179 -> 7549055 B,
# -10.1%/-10.3%), own pa+h 72806 -> 48967, AGGCPY
# 23112 -> 20429, fn-size over5000 0 -> 0 peak
# ms_json_deepcopy 3866 (import). Oracle 365 lines sha
# cfea4c78 double-run identical; JS node --jitless
# 365/365 0 diff byte-identical to before.
# ORACLE_ONLY/SKIP_NATIVE; native pending
# bear SA rerun (WIP, not PASS).
# real lib/prompt_attach.ml + real lib/json.ml against a real
# directory tree (/tmp/pa_attach_root) and real clipboard helper
# scripts; unported dependencies are verbatim closure stubs
# (tui_input types, tui_effects.base64, mime.base64_decode,
# provider_bedrock.sha256_hex, message.json type). A second
# oracle run under `env -i` covers the PATH-unset lines. The SLA
# harness mirrors the same state into PaHost (cwd, virtual FS,
# PATH, fixed clock, scripted run_capture outcomes).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/prompt_attach"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face241-prompt_attach}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/prompt_attach.ml" "$WORK/"
cp "$CRATE/tests/tui_input_stub.ml" "$WORK/tui_input.ml"
cp "$CRATE/tests/tui_effects_stub.ml" "$WORK/tui_effects.ml"
cp "$CRATE/tests/mime_stub.ml" "$WORK/mime.ml"
cp "$CRATE/tests/provider_bedrock_stub.ml" "$WORK/provider_bedrock.ml"
cp "$CRATE/tests/message_stub.ml" "$WORK/message.ml"
cp "$CRATE/tests/prompt_attach_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/tui_input.ml" "$WORK/tui_effects.ml" "$WORK/mime.ml" \
  "$WORK/provider_bedrock.ml" "$WORK/message.ml" "$WORK/json.ml" \
  "$WORK/prompt_attach.ml" "$WORK/prompt_attach_oracle.ml" \
  > "$EVIDENCE/prompt_attach_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/prompt_attach_oracle_build.log"; exit 1; }
for i in 1 2; do
  timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle$i.txt" \
    2> "$EVIDENCE/oracle_err$i.log" \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/oracle_err$i.log"; exit 1; }
  env -i OCAMLLIB="$OCAMLLIB" \
    CAML_LD_LIBRARY_PATH="$CAML_LD_LIBRARY_PATH" \
    timeout 120 "$OCAMLRUN" "$WORK/oracle" unset \
    >> "$EVIDENCE/oracle$i.txt" \
    2>> "$EVIDENCE/oracle_err$i.log" \
    || { echo "ORACLE UNSET RUN FAILED $i"; tail -5 "$EVIDENCE/oracle_err$i.log"; exit 1; }
done
diff -q "$EVIDENCE/oracle1.txt" "$EVIDENCE/oracle2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
cp "$EVIDENCE/oracle1.txt" "$EVIDENCE/prompt_attach_ocaml.txt"
cp "$EVIDENCE/oracle1.txt" "$EVIDENCE/ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/prompt_attach_ocaml.txt") (byte-identical x2)"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/prompt_attach_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/prompt_attach_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/prompt_attach_dump.err"; exit 1; }
cp "$WORK/unit.sa" "$EVIDENCE/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/unit.sa")"
step "JS leg (build-js -> node)"
(ulimit -s unlimited; timeout 600 "${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}" --fn-size-warn 1 \
   --fn-size-error "${FN_SIZE:-5000}" \
   build-js "$EVIDENCE/unit.sa" -o "$EVIDENCE/harness.mjs") \
  2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/buildjs.err" | tail -5; exit 1; }
timeout 600 node --jitless --stack-size=8000 \
  --max-old-space-size=2048 "$EVIDENCE/harness.mjs" \
  > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err"
js_rc=$?
js_lines=$(wc -l < "$EVIDENCE/js.txt")
oracle_lines=$(wc -l < "$EVIDENCE/prompt_attach_ocaml.txt")
if [ "$js_rc" -eq 0 ] && [ "$js_lines" -eq "$oracle_lines" ] && diff -u "$EVIDENCE/prompt_attach_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
  step "JS differential: $js_lines lines, 0 diff"
else
  echo "FAIL JS differential rc=$js_rc lines=$js_lines/$oracle_lines"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native pending xiaomao bear SA rerun (WIP, not PASS)"; exit 0; fi
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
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
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" \
    2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object (8 chunks, jobs 4)"
# The merge SA emit is quadratic in function size and this unit
# is ~285k SA lines; a single build-asm exceeded 3600s wall
# under multi-worker CPU contention (batch AD wall, cf.
# aisdk_native). Split the dumped unit into 8 function chunks
# (consts renamed per chunk, cross-chunk calls as @extern) and
# batch-build them; semantics unchanged.
mkdir -p "$WORK/chunks" "$WORK/chunkout"
python3 - "$WORK/unit.sa" "$WORK/chunks" 8 <<'PYEOF'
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
SA_NO_INLINE=1 timeout 3600 "$SA" build-asm \
  "$WORK/chunks/chunk0.sa" "$WORK/chunks/chunk1.sa" \
  "$WORK/chunks/chunk2.sa" "$WORK/chunks/chunk3.sa" \
  "$WORK/chunks/chunk4.sa" "$WORK/chunks/chunk5.sa" \
  "$WORK/chunks/chunk6.sa" "$WORK/chunks/chunk7.sa" \
  --object --jobs 4 --out-dir "$WORK/chunkout" \
  2> "$EVIDENCE/prompt_attach_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/prompt_attach_build.err"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  as -o "$WORK/chunkout/chunk$i.o" "$WORK/chunkout/chunk$i.s" \
    || { echo "ASSEMBLE FAILED chunk$i"; exit 1; }
done
ld -o "$WORK/unit.bin" "$WORK/chunkout"/chunk*.o "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" \
  > "$EVIDENCE/prompt_attach_sla.txt" 2> "$EVIDENCE/prompt_attach_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/prompt_attach_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/prompt_attach_sla.txt")"

if diff -u "$EVIDENCE/prompt_attach_ocaml.txt" "$EVIDENCE/prompt_attach_sla.txt" \
     > "$EVIDENCE/prompt_attach_diff.txt"; then
  echo "PASS prompt_attach object-mode differential: $(wc -l < "$EVIDENCE/prompt_attach_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/prompt_attach_verdict.txt"
else
  echo "FAIL prompt_attach object-mode differential" \
    | tee "$EVIDENCE/prompt_attach_verdict.txt"
  head -60 "$EVIDENCE/prompt_attach_diff.txt"
  exit 1
fi
step "done"
