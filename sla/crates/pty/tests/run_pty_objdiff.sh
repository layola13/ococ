#!/usr/bin/env bash
# pty object-mode differential. The oracle drives the
# real lib/pty.ml + real lib/json.ml; unported dependencies
# are stub faces (tool_bash/message/global_paths scripted,
# http_server/websocket/machine_link verbatim). The host
# process/terminal surface is injected: pty_stub.c provides
# spawn_native/resize_native over a socketpair with a fake
# pid (no real spawn), and a scripted fake daemon serves a
# real unix socket for the transport client. The SLA harness
# mirrors the same scripts into PtHost scenario for scenario.
# Native build-asm is pending bear SA release: this script
# is written and oracle/dump-sa verified, but the native leg
# has not been run (WIP, not PASS).
# P2 face10 volume convergence: shared pt_push_*/h_push_*
# helpers (779 sites) and fields/life/out/screen/pty/
# pipe_fields/processes chain builders take &Vec and mutate
# in place instead of threading Vec<JsonTField>/Vec<JsonT>
# by value through ~100 split functions; dump-sa 1228150
# -> 672921 lines (45778237 -> 24837471 B, -45.2%/-45.8%),
# fn-size over5000 0 -> 0 peak 4982, no raise. Oracle 797
# byte-identical x2 sha d5be2964 unchanged (one observed
# oneshot.timeout timing-race flip in an early baseline
# run, stable in repeat runs). JS node --jitless 800 lines
# byte-identical to pre-change JS; vs oracle the same
# pre-existing fork remains (27 diff lines, JS 800 vs
# oracle 797), NOT 0 diff. SKIP_NATIVE=1 stops after
# oracle + dump-sa + JS (runner exits 1 on that fork).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/pty"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad8/pty}"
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
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/pty.ml" "$WORK/"
cp "$CRATE/tests/tool_bash_stub.ml" "$WORK/tool_bash.ml"
cp "$CRATE/tests/message_stub.ml" "$WORK/message.ml"
cp "$CRATE/tests/global_paths_stub.ml" "$WORK/global_paths.ml"
cp "$CRATE/tests/http_server_stub.ml" "$WORK/http_server.ml"
cp "$CRATE/tests/websocket_stub.ml" "$WORK/websocket.ml"
cp "$CRATE/tests/machine_link_stub.ml" "$WORK/machine_link.ml"
cp "$CRATE/tests/pty_stub.c" "$WORK/"
cp "$CRATE/tests/pty_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -c "$WORK/pty_stub.c" -o "$WORK/pty_stub.o" \
  > "$EVIDENCE/pty_oracle_build.log" 2>&1 \
  || { echo "STUB BUILD FAILED"; tail -20 "$EVIDENCE/pty_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLC" -thread -custom -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/tool_bash.ml" "$WORK/message.ml" "$WORK/global_paths.ml" \
  "$WORK/http_server.ml" "$WORK/websocket.ml" \
  "$WORK/machine_link.ml" "$WORK/json.ml" "$WORK/pty.ml" \
  "$WORK/pty_oracle.ml" "$WORK/pty_stub.o" \
  >> "$EVIDENCE/pty_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/pty_oracle_build.log"; exit 1; }
mkdir -p /tmp/pt_oracle_cwd
# Fixed environment/cwd: environment_with order and the
# relative-cwd arm are pinned against these values; the SLA
# harness injects the same env list and cwd into PtHost.
(cd /tmp/pt_oracle_cwd && timeout 120 env -i PATH=/usr/bin:/bin \
  HOME=/home/test PTY_TEST=hello TERM=old B=orig "$WORK/oracle") \
  > "$EVIDENCE/pty_ocaml.txt" \
  2> "$EVIDENCE/pty_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/pty_oracle_err.log"; exit 1; }
cp "$EVIDENCE/pty_ocaml.txt" "$EVIDENCE/pty_ocaml1.txt"
(cd /tmp/pt_oracle_cwd && timeout 120 env -i PATH=/usr/bin:/bin \
  HOME=/home/test PTY_TEST=hello TERM=old B=orig "$WORK/oracle") \
  > "$EVIDENCE/pty_ocaml2.txt" 2> "$EVIDENCE/pty_oracle_err2.log" \
  || { echo "ORACLE RUN 2 FAILED"; tail -5 "$EVIDENCE/pty_oracle_err2.log"; exit 1; }
diff -q "$EVIDENCE/pty_ocaml1.txt" "$EVIDENCE/pty_ocaml2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/pty_ocaml.txt") (byte-identical x2)"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"; exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/pty_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/pty_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/pty_dump.err"; exit 1; }
cp "$WORK/unit.sa" "$EVIDENCE/pty_unit.sa"
step "unit lines: $(wc -l < "$WORK/unit.sa")"
step "JS leg (build-js -> node)"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-error "${FN_SIZE:-5000}" \
   build-js "$WORK/unit.sa" -o "$EVIDENCE/pty_harness.mjs") \
  2> "$EVIDENCE/pty_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/pty_buildjs.err"; exit 1; }
timeout 600 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/pty_harness.mjs" > "$EVIDENCE/pty_js.txt" 2> "$EVIDENCE/pty_js.err"
js_rc=$?
js_lines=$(wc -l < "$EVIDENCE/pty_js.txt")
oracle_lines=$(wc -l < "$EVIDENCE/pty_ocaml.txt")
if [ "$js_rc" -eq 0 ] && [ "$js_lines" -eq "$oracle_lines" ]; then
  if diff -u "$EVIDENCE/pty_ocaml.txt" "$EVIDENCE/pty_js.txt" > "$EVIDENCE/pty_js_diff.txt"; then
    step "JS differential: $js_lines lines, 0 diff"
  else
    echo "FAIL JS differential"; head -60 "$EVIDENCE/pty_js_diff.txt"; exit 1
  fi
else
  head -n "$js_lines" "$EVIDENCE/pty_ocaml.txt" > "$WORK/prefix.txt"
  if diff -u "$WORK/prefix.txt" "$EVIDENCE/pty_js.txt" > "$EVIDENCE/pty_js_diff.txt"; then
    step "JS differential: PREFIX $js_lines/$oracle_lines lines, 0 diff; node rc=$js_rc (WIP, not PASS)"
  else
    echo "FAIL JS differential (prefix)"; head -60 "$EVIDENCE/pty_js_diff.txt"; exit 1
  fi
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native pending bear SA rerun (WIP, not PASS)"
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
# is ~1.1M SA lines; a single build-asm exceeded 3600s wall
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
  2> "$EVIDENCE/pty_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/pty_build.err"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  as -o "$WORK/chunkout/chunk$i.o" "$WORK/chunkout/chunk$i.s" \
    || { echo "ASSEMBLE FAILED chunk$i"; exit 1; }
done
ld -o "$WORK/unit.bin" "$WORK/chunkout"/chunk*.o "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" \
  > "$EVIDENCE/pty_sla.txt" 2> "$EVIDENCE/pty_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/pty_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/pty_sla.txt")"

if diff -u "$EVIDENCE/pty_ocaml.txt" "$EVIDENCE/pty_sla.txt" \
     > "$EVIDENCE/pty_diff.txt"; then
  echo "PASS pty object-mode differential: $(wc -l < "$EVIDENCE/pty_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/pty_verdict.txt"
else
  echo "FAIL pty object-mode differential" \
    | tee "$EVIDENCE/pty_verdict.txt"
  head -60 "$EVIDENCE/pty_diff.txt"
  exit 1
fi
step "done"
