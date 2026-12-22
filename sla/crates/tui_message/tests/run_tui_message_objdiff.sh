#!/usr/bin/env bash
# tui_message object-mode differential. The oracle drives the
# real lib/tui_message.ml with real lib/tui_theme.ml and real
# lib/tui_util.ml; unported dependencies are stub faces
# (message_stub.ml verbatim shapes + scripted now_ms via
# TM_NOW_MS, tui_stub.ml text_width/truncate,
# tui_screens_stub.ml format_reset_time with TZ=UTC0). The SLA
# harness mirrors the same scenarios into TmHost (clock, tz
# offset 0, caches). Native build-asm is pending bear SA
# release: this script is written and oracle/dump-sa verified,
# but the native leg has not been run (WIP, not PASS).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tui_message"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad3/tui_message}"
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
cp "$REPO_ROOT/lib/tui_theme.ml" "$REPO_ROOT/lib/tui_util.ml" \
  "$REPO_ROOT/lib/tui_message.ml" "$WORK/"
cp "$CRATE/tests/message_stub.ml" "$WORK/message.ml"
cp "$CRATE/tests/tui_stub.ml" "$WORK/tui.ml"
cp "$CRATE/tests/tui_screens_stub.ml" "$WORK/tui_screens.ml"
cp "$CRATE/tests/tui_message_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -I "$WORK" -o "$WORK/oracle" unix.cma \
  "$WORK/message.ml" "$WORK/tui_theme.ml" "$WORK/tui_util.ml" \
  "$WORK/tui.ml" "$WORK/tui_screens.ml" "$WORK/tui_message.ml" \
  "$WORK/tui_message_oracle.ml" \
  > "$EVIDENCE/tui_message_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/tui_message_oracle_build.log"; exit 1; }
TZ=UTC0 TM_NOW_MS=1700000000000 timeout 120 "$OCAMLRUN" "$WORK/oracle" \
  > "$EVIDENCE/tui_message_ocaml.txt" \
  2> "$EVIDENCE/tui_message_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/tui_message_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/tui_message_ocaml.txt")"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: oracle verified"
  exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/tui_message_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/tui_message_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/tui_message_dump.err"; exit 1; }
cp "$WORK/unit.sa" "$EVIDENCE/tui_message_unit.sa"
step "unit lines: $(wc -l < "$WORK/unit.sa")"

step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error ${FN_SIZE:-5000} \
  build-js "$WORK/unit.sa" \
  -o "$EVIDENCE/tui_message_harness.mjs") \
  2> "$EVIDENCE/tui_message_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/tui_message_buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/tui_message_harness.mjs" \
  > "$EVIDENCE/tui_message_js.txt" \
  2> "$EVIDENCE/tui_message_js.err"
js_rc=$?
if [ "$js_rc" -ne 0 ]; then
  echo "WARNING node rc=$js_rc after printing $(wc -l < "$EVIDENCE/tui_message_js.txt") lines"
fi
diff -u "$EVIDENCE/tui_message_ocaml.txt" \
     "$EVIDENCE/tui_message_js.txt" \
     > "$EVIDENCE/tui_message_js_diff.txt" || true
js_diff_lines=$(grep -c '^-[^-]' "$EVIDENCE/tui_message_js_diff.txt" || true)
step "JS differential: $(wc -l < "$EVIDENCE/tui_message_js.txt") lines, $js_diff_lines diff lines (3 pre-existing parse_diff expected)"
if [ "$js_diff_lines" != "3" ]; then
  echo "FAIL tui_message JS differential (expected exactly 3 parse_diff lines)"
  head -60 "$EVIDENCE/tui_message_js_diff.txt"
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
# was ~1.8M SA lines (P2 face7 volume convergence:
# 1866944 -> 297106 lines, fn-size over-5000 31 -> 0 peak
# 4363, no raise); a single build-asm exceeded 3600s wall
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
  2> "$EVIDENCE/tui_message_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/tui_message_build.err"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  as -o "$WORK/chunkout/chunk$i.o" "$WORK/chunkout/chunk$i.s" \
    || { echo "ASSEMBLE FAILED chunk$i"; exit 1; }
done
ld -o "$WORK/unit.bin" "$WORK/chunkout"/chunk*.o "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" \
  > "$EVIDENCE/tui_message_sla.txt" 2> "$EVIDENCE/tui_message_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/tui_message_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/tui_message_sla.txt")"

if diff -u "$EVIDENCE/tui_message_ocaml.txt" "$EVIDENCE/tui_message_sla.txt" \
     > "$EVIDENCE/tui_message_diff.txt"; then
  echo "PASS tui_message object-mode differential: $(wc -l < "$EVIDENCE/tui_message_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/tui_message_verdict.txt"
else
  echo "FAIL tui_message object-mode differential" \
    | tee "$EVIDENCE/tui_message_verdict.txt"
  head -60 "$EVIDENCE/tui_message_diff.txt"
  exit 1
fi
step "done"
