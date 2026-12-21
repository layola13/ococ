#!/usr/bin/env bash
# acp object-mode differential. The oracle drives the real
# lib/acp.ml with real lib/json.ml, lib/message.ml,
# lib/session.ml and lib/unicode_norm.ml under TZ=UTC0;
# permission/session_store/session_deep/sqlite_store/
# tool_patch/tool_edit/catalog_fetch are stub faces (verbatim
# extractions where behavior matters). The SLA harness mirrors
# the scenarios with injected host state. Crate-level fn-size
# raise per xiaomao ruling relay 74991 (GAPS AD4-acp-4):
# --fn-size-error 150000 (max h_history_messages 119210 of 103
# functions over the default 5000) and SA_MAX_SOURCE_BYTES
# 536870912 (unit ~82MB over the 64MiB cap); representation
# rework is deferred. The native leg and any self-check leg
# (interp: SA --fn-size-error 150000 run acp_unit.sa with the
# same SA_MAX_SOURCE_BYTES) must use exactly these limits, and
# the rerun (bear SA) must apply the same raise. AD8 adds
# oracle-x2 (byte-identical, TZ=UTC0) and a JS leg
# (build-js -> node) at the same crate FN_SIZE_ERROR; the
# 5000 default guard is NOT met by this crate (peak
# ~119210, AD4-acp-4) and is not claimed. Native leg has
# not been run yet (WIP, not PASS). ORACLE_ONLY=1 stops
# after the oracle leg; SKIP_NATIVE=1 stops after JS leg.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/acp"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad8/acp}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci_local}"
# Crate-level limits (relay 74991, GAPS AD4-acp-4): same values
# for the native leg, self-check legs and the bear-SA rerun.
FN_SIZE_ERROR="${FN_SIZE_ERROR:-150000}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
mkdir -p "$EVIDENCE"
# Unit/chunks are ~82MB+: keep work in EVIDENCE, not /tmp tmpfs.
WORK="$(mktemp -d "$EVIDENCE/.work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/unicode_norm.ml" \
   "$REPO_ROOT/lib/message.ml" "$REPO_ROOT/lib/session.ml" \
   "$REPO_ROOT/lib/acp.ml" "$WORK/"
cp "$CRATE/tests/permission_stub.ml" "$WORK/permission.ml"
cp "$CRATE/tests/session_store_stub.ml" "$WORK/session_store.ml"
cp "$CRATE/tests/session_deep_stub.ml" "$WORK/session_deep.ml"
cp "$CRATE/tests/sqlite_store_stub.ml" "$WORK/sqlite_store.ml"
cp "$CRATE/tests/tool_edit_stub.ml" "$WORK/tool_edit.ml"
cp "$CRATE/tests/tool_patch_stub.ml" "$WORK/tool_patch.ml"
cp "$CRATE/tests/catalog_fetch_stub.ml" "$WORK/catalog_fetch.ml"
cp "$CRATE/tests/acp_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/unicode_norm.ml" "$WORK/message.ml" \
  "$WORK/session.ml" "$WORK/permission.ml" "$WORK/session_store.ml" \
  "$WORK/session_deep.ml" "$WORK/sqlite_store.ml" "$WORK/tool_edit.ml" \
  "$WORK/tool_patch.ml" "$WORK/catalog_fetch.ml" "$WORK/acp.ml" \
  "$WORK/acp_oracle.ml" \
  > "$EVIDENCE/acp_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/acp_oracle_build.log"; exit 1; }
for i in 1 2; do
  TZ=UTC0 timeout 120 "$OCAMLRUN" "$WORK/oracle" \
    > "$EVIDENCE/ocaml$i.txt" 2> "$EVIDENCE/oracle_err$i.log" \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/oracle_err$i.log"; exit 1; }
done
cp "$EVIDENCE/ocaml1.txt" "$EVIDENCE/acp_ocaml.txt"
diff -q "$EVIDENCE/ocaml1.txt" "$EVIDENCE/ocaml2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/acp_ocaml.txt") (byte-identical x2)"
[ -s "$EVIDENCE/acp_ocaml.txt" ] || { echo "ORACLE EMPTY"; exit 1; }
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/acp_harness.sla" \
  > "$EVIDENCE/acp_unit.sa" 2> "$EVIDENCE/acp_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/acp_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/acp_unit.sa")"
step "JS leg (build-js -> node)"
(ulimit -s unlimited; timeout 900 "$SA" --fn-size-warn 1 \
   --fn-size-error "$FN_SIZE_ERROR" \
   build-js "$EVIDENCE/acp_unit.sa" -o "$EVIDENCE/harness.mjs") \
  2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/buildjs.err" | tail -5; exit 1; }
peak=$(grep -o "has [0-9]* instructions" "$EVIDENCE/buildjs.err" \
  | grep -o "[0-9]*" | sort -n | tail -1)
over5000=$(grep -o "has [0-9]* instructions" "$EVIDENCE/buildjs.err" \
  | grep -o "[0-9]*" | awk '$1 > 5000' | wc -l)
step "fn-size peak: ${peak:-0} (crate guard $FN_SIZE_ERROR; $over5000 functions over 5000, AD4-acp-4)"
timeout 900 node --jitless --stack-size=8000 --max-old-space-size=4096 \
  "$EVIDENCE/harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err"
js_rc=$?
js_lines=$(wc -l < "$EVIDENCE/js.txt")
oracle_lines=$(wc -l < "$EVIDENCE/acp_ocaml.txt")
# JS report: AD11 aligned the harness server/cat/plain/db/
# stdio scenarios with the oracle and fixed the by-value
# state-mutation losses (GAPS AD11-acp-1); JS is 731/731
# 0 diff. Report the common prefix and diff size honestly
# and let the native leg decide PASS.
diff -u "$EVIDENCE/acp_ocaml.txt" "$EVIDENCE/js.txt" \
  > "$EVIDENCE/js_diff.txt" || true
prefix=$(python3 - "$EVIDENCE/acp_ocaml.txt" "$EVIDENCE/js.txt" <<'PYEOF2'
import sys
a=open(sys.argv[1]).read().splitlines()
b=open(sys.argv[2]).read().splitlines()
n=0
for x,y in zip(a,b):
    if x!=y: break
    n+=1
print(n)
PYEOF2
)
step "JS differential: prefix $prefix lines identical, js $js_lines/$oracle_lines lines, node rc=$js_rc, diff in js_diff.txt (WIP, not PASS)"
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS segmented (see above); native leg pending bear SA rerun with --fn-size-error $FN_SIZE_ERROR SA_MAX_SOURCE_BYTES=$SA_MAX_SOURCE_BYTES (WIP, not PASS)"
  exit 0
fi
python3 - "$EVIDENCE/acp_unit.sa" "$WORK/runtime.sa" <<'PYEOF'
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
  timeout 120 "$SA" --fn-size-error "$FN_SIZE_ERROR" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" \
    2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object (8 chunks, jobs 4)"
# The merge SA emit is quadratic in function size and this unit
# is ~2.2M SA lines; a single build-asm exceeded 3600s wall
# under multi-worker CPU contention (batch AD wall, cf.
# aisdk_native). Split the dumped unit into 8 function chunks
# (consts renamed per chunk, cross-chunk calls as @extern) and
# batch-build them; semantics unchanged.
mkdir -p "$WORK/chunks" "$WORK/chunkout"
python3 - "$EVIDENCE/acp_unit.sa" "$WORK/chunks" 8 <<'PYEOF'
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
SA_NO_INLINE=1 timeout "${BUILD_TIMEOUT:-3600}" "$SA" --fn-size-error "$FN_SIZE_ERROR" build-asm \
  "$WORK/chunks/chunk0.sa" "$WORK/chunks/chunk1.sa" \
  "$WORK/chunks/chunk2.sa" "$WORK/chunks/chunk3.sa" \
  "$WORK/chunks/chunk4.sa" "$WORK/chunks/chunk5.sa" \
  "$WORK/chunks/chunk6.sa" "$WORK/chunks/chunk7.sa" \
  --object --jobs 4 --out-dir "$WORK/chunkout" \
  2> "$EVIDENCE/acp_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/acp_build.err"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  as -o "$WORK/chunkout/chunk$i.o" "$WORK/chunkout/chunk$i.s" \
    || { echo "ASSEMBLE FAILED chunk$i"; exit 1; }
done
ld -o "$WORK/unit.bin" "$WORK/chunkout"/chunk*.o "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" \
  > "$EVIDENCE/acp_sla.txt" 2> "$EVIDENCE/acp_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/acp_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/acp_sla.txt")"

if diff -u "$EVIDENCE/acp_ocaml.txt" "$EVIDENCE/acp_sla.txt" \
     > "$EVIDENCE/acp_diff.txt"; then
  echo "PASS acp object-mode differential: $(wc -l < "$EVIDENCE/acp_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/acp_verdict.txt"
else
  echo "FAIL acp object-mode differential" \
    | tee "$EVIDENCE/acp_verdict.txt"
  head -60 "$EVIDENCE/acp_diff.txt"
  exit 1
fi
step "done"
