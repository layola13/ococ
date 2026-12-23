#!/usr/bin/env bash
# P2 face243 third convergence (scheme A widened
# three crates ai_loop/tool_updates/api_with,
# recon relay 83757, xiaomao DM 83767, probe
# relay 83790): local slim AlValue/AlField +
# JSONC parser/render/clone/canon (face225/
# face232 blocks renamed alv_*) in the
# tool_updates layer replacing json crate
# JsonG/JsonGField + JsonT/JsonTField/
# jsonm_parse/jsonm_to_string/json_t_clone/
# jsong_canon/jsong_esc; json @imports deleted
# at all three sites, packed-Str public surface
# unchanged, no external SLA @import consumers.
# Widening: api_with aw_jsong_to_t/aw_t_to_jsong
# identity conversions delegate to
# alv_clone_value, four arr/obj helpers dropped
# (api_with unit 175997 -> 166969).
# ai_loop dump-sa 288087 -> 183780 lines
# (10329067 -> 6528601 B, -36.2%), probe =
# final, AGGCPY 30633 -> 18305, over5000 0
# peak h_content_value 4923 unchanged no raise,
# oracle 136 sha ffeabc46 double-run identical,
# JS jitless 136/136 0 diff byte-identical to
# before. GAPS P2-ai_loop-3; native pending
# xiaomao bear SA rerun after face242, WIP not
# PASS.
# ai_loop object-mode differential. The oracle drives the
# real lib/ai_loop.ml over real lib/json.ml + real
# lib/tool_updates.ml, with ai_http_runtime_stub.ml
# providing the verbatim is_tool_result_value /
# default_tool_result_value face (the only Ai_http_runtime
# functions ai_loop calls; SLA carries them as local
# helpers). Closures (declarable/placeable/execute/
# to_model_output/output_valid/until/map f) are scripted
# P2 face19 volume convergence: al_push_* helpers
# (Vec<T> by value -> Vec<T>) converted to &Vec<T>
# in place at 210 call sites, harness e/m/l Vec chains
# collapsed to single-holder pushes; dump-sa 667924
# -> 605691 lines (24490626 -> 22145657 B,
# -9.3%/-9.6%), fn-size over5000 0 -> 0 peak
# al_map_adds 4989, no raise. Oracle 136 lines sha
# ffeabc46. JS 136/136 0 diff, byte-identical to the
# pre-change JS output (node OOM-on-exit after
# printing on this VM, both before and after).
# P2 face198 round-2: wrapper carriers + collect/loop
# state Vec<JsonG> -> lossless packed JsonG text
# (tool_pack_jsong), AlToolCall.payload packed;
# dump-sa 498985 -> 288087 lines (-42.3%), AGGCPY
# lines 61148 -> 30633, over5000 0 peak 4923,
# oracle 136 double-run, JS 136/136 0 diff
# byte-identical; GAPS P2-ai_loop-2; WIP not PASS.
# host modes mirrored on both sides; no network/clock/
# randomness. ORACLE_ONLY=1 stops after the oracle leg;
# SKIP_NATIVE=1 stops after oracle + dump-sa + JS. Native
# leg written, pending bear SA rerun by xiaomao (WIP).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/ai_loop"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face243-ai_loop}"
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
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/tool_updates.ml" \
   "$REPO_ROOT/lib/ai_loop.ml" "$WORK/"
cp "$CRATE/tests/ai_http_runtime_stub.ml" "$WORK/ai_http_runtime.ml"
cp "$CRATE/tests/ai_loop_oracle.ml" "$WORK/"
timeout 180 "$OCAMLC" -thread -custom -I "$WORK" -o "$WORK/oracle" \
  unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/tool_updates.ml" \
  "$WORK/ai_http_runtime.ml" "$WORK/ai_loop.ml" \
  "$WORK/ai_loop_oracle.ml" \
  > "$EVIDENCE/ai_loop_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/ai_loop_oracle_build.log"; exit 1; }
# No scrub needed: deterministic scripted host modes only.
for i in 1 2; do
  timeout 180 "$WORK/oracle" \
    > "$EVIDENCE/oracle$i.txt" \
    2> "$EVIDENCE/oracle_err$i.log" \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/oracle_err$i.log"; exit 1; }
done
diff -q "$EVIDENCE/oracle1.txt" "$EVIDENCE/oracle2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
cp "$EVIDENCE/oracle1.txt" "$EVIDENCE/ai_loop_ocaml.txt"
cp "$EVIDENCE/oracle1.txt" "$EVIDENCE/ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/ai_loop_ocaml.txt") (byte-identical x2)"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
# Keep the dumped unit in
# EVIDENCE, not the mktemp dir (/tmp tmpfs is small).
timeout 180 "$TEST_SLA" --dump-sa "$CRATE/tests/ai_loop_harness.sla" \
  > "$EVIDENCE/ai_loop_unit.sa" 2> "$EVIDENCE/ai_loop_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/ai_loop_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/ai_loop_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
# build-js at the default fn-size 5000 (AD12 split round
# cleared the old 7000 raise) and an unlimited stack on
# this unit size (plain run stack-overflows).
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error ${FN_SIZE:-5000} \
  build-js "$EVIDENCE/ai_loop_unit.sa" \
  -o "$EVIDENCE/ai_loop_harness.mjs") \
  2> "$EVIDENCE/ai_loop_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/ai_loop_buildjs.err"; exit 1; }
# Node prints all 136 lines then is OOM-killed during exit
# cleanup on this VM (cgroup); the diff below is the JS
# verdict, a nonzero node rc with 0 diff is warned, not
# hidden (see sla/GAPS.md AD4-ai_loop-4).
timeout 600 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/ai_loop_harness.mjs" \
  > "$EVIDENCE/ai_loop_js.txt" \
  2> "$EVIDENCE/ai_loop_js.err"
js_rc=$?
if [ "$js_rc" -ne 0 ]; then
  echo "WARNING node rc=$js_rc after printing $(wc -l < "$EVIDENCE/ai_loop_js.txt") lines (exit OOM on this VM)"
fi
if diff -u "$EVIDENCE/ai_loop_ocaml.txt" \
     "$EVIDENCE/ai_loop_js.txt" \
     > "$EVIDENCE/ai_loop_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/ai_loop_js.txt") lines, 0 diff"
else
  echo "FAIL ai_loop JS differential"
  head -60 "$EVIDENCE/ai_loop_js_diff.txt"
  exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi

# ---- native leg: written, pending bear SA rerun (WIP) ----
# fn-size default 5000 since AD12 (see sla/GAPS.md
# AD12-ai_loop-1); SA must point at bear SA for native leg.
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
python3 - "$EVIDENCE/ai_loop_unit.sa" "$WORK/runtime.sa" <<'PYEOF'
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
python3 - "$EVIDENCE/ai_loop_unit.sa" "$WORK/chunks" 8 <<'PYEOF'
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
  2> "$EVIDENCE/ai_loop_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/ai_loop_build.err"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  as -o "$WORK/chunkout/chunk$i.o" "$WORK/chunkout/chunk$i.s" \
    || { echo "ASSEMBLE FAILED chunk$i"; exit 1; }
done
ld -o "$WORK/unit.bin" "$WORK/chunkout"/chunk*.o "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 180 "$WORK/unit.bin" \
  > "$EVIDENCE/ai_loop_sla.txt" 2> "$EVIDENCE/ai_loop_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/ai_loop_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/ai_loop_sla.txt")"

if diff -u "$EVIDENCE/ai_loop_ocaml.txt" "$EVIDENCE/ai_loop_sla.txt" \
     > "$EVIDENCE/ai_loop_diff.txt"; then
  echo "PASS ai_loop object-mode differential: $(wc -l < "$EVIDENCE/ai_loop_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/ai_loop_verdict.txt"
else
  echo "FAIL ai_loop object-mode differential" \
    | tee "$EVIDENCE/ai_loop_verdict.txt"
  head -60 "$EVIDENCE/ai_loop_diff.txt"
  exit 1
fi
step "done"
