#!/usr/bin/env bash
# blob_store object-mode differential. The oracle drives the
# P2 face230 third convergence (scheme A, baseline relay
# 83099, probe relay 83109): local slim BlValue/BlField +
# local JSONC parser + bl_render replace JsonT/jsonm_parse/
# jsonm_to_string/json_find, json @import deleted (no
# external SLA consumers, public signatures unchanged);
# widened bs_json_string_field/time to in-place first-match
# field scans, blv_find/blv_clone chain deleted; dump-sa
# 186371 -> 75269 lines (6625215 -> 2646179 B, -59.6%),
# probe 82505 (-55.7%), AGGCPY lines 20278 -> 7364,
# over5000 0 -> 0 peak bs_content 4265 -> 4265 no raise,
# oracle 2046 sha 37317049 double-run identical, JS
# jitless 2046/2046 0 diff byte-identical to before,
# runner gained oracle double-run + JS stack-size; GAPS
# P2-blob_store-3; native pending xiaomao bear SA rerun
# after face229, WIP not PASS.
# P2 face171 second convergence (stacked 6b1e56c):
# BsOkInfo/BsListOk infos and bs_update metadata carry
# JSON text entry tables instead of typed JsonT
# (bs_entry/bs_object_json, escaping mirrors
# jsonm_to_string); dump-sa 214811 -> 186371 lines
# (7645205 -> 6625215 B, -13.2%/-13.3%), own
# 82795 -> 54354, over5000 0 peak bs_content 4265,
# oracle 2046 sha 37317049 double-run, JS jitless
# 2046/2046 0 diff byte-identical to before.
# GAPS P2-blob_store-2. WIP, not PASS.
# P2 face48 volume convergence: shared bsp_push_*/
# h_push_* helpers at 492 push sites (3 nested-Vec
# sites left direct); dump-sa 306261 -> 229659
# lines (11032739 -> 8183126 B, -25.0%/-25.8%),
# fn-size over5000 0 -> 0 peak bs_write 4872.
# Oracle 2046 lines sha 37317049 (runner double-run
# byte-identical); JS leg via this runner 2046
# lines 0 diff byte-identical to before. Native
# pending bear SA rerun (WIP, not PASS).
# real lib/blob_store.ml + real lib/json.ml against a real
# directory tree (/tmp/bs_blob_root); unported dependencies
# are stub faces (message_stub.ml scripted Identifier,
# mime_stub.ml verbatim detect_media_type,
# provider_bedrock_stub.ml verbatim sha256_hex,
# sqlite_store_stub.ml in-memory SQL interpreter with scripted
# clock/failure knobs). The SLA harness mirrors the same state
# into BsHost (virtual FS, DB rows/refs, id script, clock,
# failure knobs). Native build-asm is pending bear SA release:
# this script is written and oracle/dump-sa verified, but the
# native leg has not been run (WIP, not PASS).
# ORACLE_ONLY=1 stops after the oracle leg; SKIP_NATIVE=1 stops
# after oracle + dump-sa + JS (node --jitless) legs. JS leg
# builds at --fn-size-error 5000 (no raise; every function is
# under the guard, ADnext-blob_store-5).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/blob_store"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face230-blob_store}"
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
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/blob_store.ml" "$WORK/"
cp "$CRATE/tests/message_stub.ml" "$WORK/message.ml"
cp "$CRATE/tests/mime_stub.ml" "$WORK/mime.ml"
cp "$CRATE/tests/provider_bedrock_stub.ml" "$WORK/provider_bedrock.ml"
cp "$CRATE/tests/sqlite_store_stub.ml" "$WORK/sqlite_store.ml"
cp "$CRATE/tests/blob_store_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/message.ml" "$WORK/mime.ml" "$WORK/provider_bedrock.ml" \
  "$WORK/sqlite_store.ml" "$WORK/json.ml" "$WORK/blob_store.ml" \
  "$WORK/blob_store_oracle.ml" \
  > "$EVIDENCE/blob_store_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/blob_store_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/blob_store_ocaml.txt" \
  2> "$EVIDENCE/blob_store_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/blob_store_oracle_err.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/blob_store_ocaml2.txt" \
  2> "$EVIDENCE/blob_store_oracle_err2.log" \
  || { echo "ORACLE RUN2 FAILED"; tail -5 "$EVIDENCE/blob_store_oracle_err2.log"; exit 1; }
cmp "$EVIDENCE/blob_store_ocaml.txt" "$EVIDENCE/blob_store_ocaml2.txt" \
  || { echo "ORACLE DOUBLE-RUN MISMATCH"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/blob_store_ocaml.txt")"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/blob_store_harness.sla" \
  > "$EVIDENCE/blob_store_unit.sa" 2> "$EVIDENCE/blob_store_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/blob_store_dump.err"; exit 1; }
cp "$EVIDENCE/blob_store_unit.sa" "$WORK/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/blob_store_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/blob_store_unit.sa" \
  -o "$EVIDENCE/blob_store_harness.mjs") \
  2> "$EVIDENCE/blob_store_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/blob_store_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 --max-old-space-size=4096 \
  "$EVIDENCE/blob_store_harness.mjs" \
  > "$EVIDENCE/blob_store_js.txt" \
  2> "$EVIDENCE/blob_store_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/blob_store_js.err"; exit 1; }
if diff -u "$EVIDENCE/blob_store_ocaml.txt" \
     "$EVIDENCE/blob_store_js.txt" \
     > "$EVIDENCE/blob_store_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/blob_store_js.txt") lines, 0 diff"
else
  echo "FAIL blob_store JS differential"
  head -60 "$EVIDENCE/blob_store_js_diff.txt"
  exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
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
# is ~255k SA lines; a single build-asm exceeded 3600s wall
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
  2> "$EVIDENCE/blob_store_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/blob_store_build.err"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  as -o "$WORK/chunkout/chunk$i.o" "$WORK/chunkout/chunk$i.s" \
    || { echo "ASSEMBLE FAILED chunk$i"; exit 1; }
done
ld -o "$WORK/unit.bin" "$WORK/chunkout"/chunk*.o "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" \
  > "$EVIDENCE/blob_store_sla.txt" 2> "$EVIDENCE/blob_store_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/blob_store_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/blob_store_sla.txt")"

if diff -u "$EVIDENCE/blob_store_ocaml.txt" "$EVIDENCE/blob_store_sla.txt" \
     > "$EVIDENCE/blob_store_diff.txt"; then
  echo "PASS blob_store object-mode differential: $(wc -l < "$EVIDENCE/blob_store_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/blob_store_verdict.txt"
else
  echo "FAIL blob_store object-mode differential" \
    | tee "$EVIDENCE/blob_store_verdict.txt"
  head -60 "$EVIDENCE/blob_store_diff.txt"
  exit 1
fi
step "done"
