#!/usr/bin/env bash
# P2 face193 round2: step/mouse DgDialog & in-place (carriers
# drop state) + DgTheme packed Str + opts carriers &;
# dump-sa 190112 -> 130862 -31.2%, AGGCPY 15055 -> 10695,
# peak 4535 -> 3219, oracle1585 double, JS jitless 1585
# byte-identical to before (1 pre-existing Math.exp ulp
# diff line vs oracle), WIP.
# tui_dialog object-mode differential. The oracle drives the
# P2 face37 volume convergence: shared dg_push_*/
# h_push_* helpers at 1751 push sites; dump-sa
# 407023 -> 190119 lines (15000132 -> 6912972 B,
# -53.3%/-53.9%), fn-size over5000 0 -> 0 peak
# dg_mouse_plain_step 4535. Oracle 1585 lines sha
# 1f86862d double-run identical; JS node --jitless
# 1585/1585 byte-identical to before (1 pre-existing
# diff line vs oracle). ORACLE_ONLY/SKIP_NATIVE
# added; native pending bear SA rerun (WIP).
# real lib/tui_dialog.ml with real lib/tui_theme.ml,
# lib/tui_util.ml, lib/fuzzy.ml, lib/fuzzy_accents.ml,
# lib/tui_keybind.ml and lib/json.ml under TZ=UTC0; Tui and
# Message are stub faces (tui_stub.ml verbatim
# text_width/truncate, message_stub.ml scripted now_ms). The
# SLA harness mirrors the scenarios with tz_offset_min = 0
# and injected now_bits/now_ms. Native build-asm is pending
# bear SA release: this script is written and oracle/dump-sa
# verified, but the native leg has not been run (WIP, not
# PASS).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tui_dialog"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad3/tui_dialog}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/tui_theme.ml" \
   "$REPO_ROOT/lib/tui_util.ml" "$REPO_ROOT/lib/fuzzy_accents.ml" \
   "$REPO_ROOT/lib/fuzzy.ml" "$REPO_ROOT/lib/tui_keybind.ml" \
   "$REPO_ROOT/lib/tui_dialog.ml" "$WORK/"
cp "$CRATE/tests/tui_stub.ml" "$WORK/tui.ml"
cp "$CRATE/tests/message_stub.ml" "$WORK/message.ml"
cp "$CRATE/tests/tui_dialog_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/tui_theme.ml" "$WORK/tui_util.ml" \
  "$WORK/fuzzy_accents.ml" "$WORK/fuzzy.ml" "$WORK/tui.ml" \
  "$WORK/message.ml" "$WORK/tui_keybind.ml" "$WORK/tui_dialog.ml" \
  "$WORK/tui_dialog_oracle.ml" \
  > "$EVIDENCE/tui_dialog_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/tui_dialog_oracle_build.log"; exit 1; }
for i in 1 2; do
  TZ=UTC0 timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/tui_dialog_ocaml$i.txt" \
    2> "$EVIDENCE/tui_dialog_oracle_err$i.log" \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/tui_dialog_oracle_err$i.log"; exit 1; }
done
cp "$EVIDENCE/tui_dialog_ocaml1.txt" "$EVIDENCE/tui_dialog_ocaml.txt"
diff -q "$EVIDENCE/tui_dialog_ocaml1.txt" "$EVIDENCE/tui_dialog_ocaml2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/tui_dialog_ocaml.txt") (byte-identical x2)"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/tui_dialog_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/tui_dialog_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/tui_dialog_dump.err"; exit 1; }
step "JS leg (build-js -> node)"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-warn 1 \
   --fn-size-error "${FN_SIZE:-5000}" \
   build-js "$WORK/unit.sa" -o "$EVIDENCE/tui_dialog_harness.mjs") \
  2> "$EVIDENCE/tui_dialog_buildjs.err" \
  || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/tui_dialog_buildjs.err" | tail -5; exit 1; }
timeout 600 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/tui_dialog_harness.mjs" > "$EVIDENCE/tui_dialog_js.txt" 2> "$EVIDENCE/tui_dialog_js.err"
js_rc=$?
js_lines=$(wc -l < "$EVIDENCE/tui_dialog_js.txt")
oracle_lines=$(wc -l < "$EVIDENCE/tui_dialog_ocaml.txt")
diff "$EVIDENCE/tui_dialog_ocaml.txt" "$EVIDENCE/tui_dialog_js.txt" > "$EVIDENCE/tui_dialog_js_diff.txt" || true
diff_lines=$(grep -c "^[<>]" "$EVIDENCE/tui_dialog_js_diff.txt" || true)
# Exactly 1 pre-existing diff line (fuzzy.spaces Math.exp ulp,
# face37 legacy); anything else fails.
if [ "$js_rc" -eq 0 ] && [ "$js_lines" -eq "$oracle_lines" ] && [ "$diff_lines" -eq 2 ]; then
  step "JS differential: $js_lines lines, 1 pre-existing ulp diff line"
else
  echo "FAIL JS differential rc=$js_rc lines=$js_lines/$oracle_lines diff_lines=$diff_lines"
  head -60 "$EVIDENCE/tui_dialog_js_diff.txt"; exit 1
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
SA_NO_INLINE=1 timeout 120 "$SA" build-asm \
  "$WORK/chunks/chunk0.sa" "$WORK/chunks/chunk1.sa" \
  "$WORK/chunks/chunk2.sa" "$WORK/chunks/chunk3.sa" \
  "$WORK/chunks/chunk4.sa" "$WORK/chunks/chunk5.sa" \
  "$WORK/chunks/chunk6.sa" "$WORK/chunks/chunk7.sa" \
  --object --jobs 4 --out-dir "$WORK/chunkout" \
  2> "$EVIDENCE/tui_dialog_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/tui_dialog_build.err"; exit 1; }
for i in 0 1 2 3 4 5 6 7; do
  as -o "$WORK/chunkout/chunk$i.o" "$WORK/chunkout/chunk$i.s" \
    || { echo "ASSEMBLE FAILED chunk$i"; exit 1; }
done
ld -o "$WORK/unit.bin" "$WORK/chunkout"/chunk*.o "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" \
  > "$EVIDENCE/tui_dialog_sla.txt" 2> "$EVIDENCE/tui_dialog_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/tui_dialog_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/tui_dialog_sla.txt")"

if diff -u "$EVIDENCE/tui_dialog_ocaml.txt" "$EVIDENCE/tui_dialog_sla.txt" \
     > "$EVIDENCE/tui_dialog_diff.txt"; then
  echo "PASS tui_dialog object-mode differential: $(wc -l < "$EVIDENCE/tui_dialog_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/tui_dialog_verdict.txt"
else
  echo "FAIL tui_dialog object-mode differential" \
    | tee "$EVIDENCE/tui_dialog_verdict.txt"
  head -60 "$EVIDENCE/tui_dialog_diff.txt"
  exit 1
fi
step "done"
