#!/usr/bin/env bash
# config_update object-mode differential: OCaml oracle (real
# P2 face195 round2 volume convergence: parser
# carriers deleted (&CuParser in-place + value/
# scalar direct return), cu_lookup index direct-
# read + nested index helpers; dump-sa 210127
# -> 184416 lines (-12.2%), AGGCPY lines
# 23140 -> 19931, fn-size over5000 0 -> 0 peak
# cu_parse_scalar 4050 -> jval_clone 3427
# (import). Oracle 57 lines sha fe8b6825
# double-run identical; JS node --jitless 57/57
# 0 diff byte-identical to before. Runner gained
# oracle double-run + RUN_JS JS leg; native
# pending bear SA rerun (WIP, not PASS).
# fixture tree under FIXDIR, OPENCODE_CONFIG_DIR=$FIX/xdg/
# opencode) vs SLA port compiled natively with the same
# fixture injected as CuFsFacts (GAPS.md G65). Oracle output
# paths are normalized $WORK/fix -> /fix. Every step capped
# at 120s (user rule 2026-12-20).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/config_update"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-p-evidence}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
for f in json.ml jsonc_edit.ml global_paths.ml config_discovery.ml config_update.ml; do
  cp "$REPO_ROOT/lib/$f" "$WORK/"
done
cp "$CRATE/tests/config_update_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/jsonc_edit.ml" "$WORK/global_paths.ml" \
  "$WORK/config_discovery.ml" "$WORK/config_update.ml" \
  "$WORK/config_update_oracle.ml" > "$EVIDENCE/config_update_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/config_update_oracle_build.log"; exit 1; }
for i in 1 2; do
  mkdir -p "$WORK/fix$i"
  FIXDIR="$WORK/fix$i" OPENCODE_CONFIG_DIR="$WORK/fix$i/xdg/opencode" HOME="$WORK/fix$i/home" \
    timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle$i.txt" 2> "$EVIDENCE/config_update_oracle_err$i.log" \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/config_update_oracle_err$i.log"; exit 1; }
  sed -i "s|$WORK/fix$i|/fix|g" "$EVIDENCE/oracle$i.txt"
done
cp "$EVIDENCE/oracle1.txt" "$EVIDENCE/config_update_ocaml.txt"
diff -q "$EVIDENCE/oracle1.txt" "$EVIDENCE/oracle2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/config_update_ocaml.txt") (byte-identical x2)"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/config_update_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/config_update_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/config_update_dump.err"; exit 1; }
if [ "${RUN_JS:-0}" = "1" ]; then
  step "JS leg (build-js -> node)"
  (ulimit -s unlimited; timeout 600 "$SA" --fn-size-warn 1 \
     --fn-size-error "${FN_SIZE:-5000}" \
     build-js "$WORK/unit.sa" -o "$EVIDENCE/harness.mjs") \
    2> "$EVIDENCE/buildjs.err" \
    || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/buildjs.err" | tail -5; exit 1; }
  timeout 600 node --jitless --stack-size=8000 --max-old-space-size=2048 \
    "$EVIDENCE/harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err"
  js_rc=$?
  js_lines=$(wc -l < "$EVIDENCE/js.txt")
  oracle_lines=$(wc -l < "$EVIDENCE/config_update_ocaml.txt")
  diff "$EVIDENCE/config_update_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt" || true
  diff_lines=$(grep -c "^[<>]" "$EVIDENCE/js_diff.txt" || true)
  step "JS lines: $js_lines (oracle $oracle_lines, diff lines $diff_lines, node rc $js_rc)"
  if [ "$js_rc" != "0" ] || [ "$diff_lines" != "0" ]; then
    echo "FAIL JS leg"; head -20 "$EVIDENCE/js_diff.txt"; exit 1
  fi
  echo "PASS JS leg: $js_lines/$oracle_lines 0 diff"
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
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
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/config_update_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/config_update_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/config_update_sla.txt" 2> "$EVIDENCE/config_update_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/config_update_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/config_update_sla.txt")"

if diff -u "$EVIDENCE/config_update_ocaml.txt" "$EVIDENCE/config_update_sla.txt" > "$EVIDENCE/config_update_diff.txt"; then
  echo "PASS config_update object-mode differential: $(wc -l < "$EVIDENCE/config_update_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/config_update_verdict.txt"
else
  echo "FAIL config_update object-mode differential" | tee "$EVIDENCE/config_update_verdict.txt"
  head -40 "$EVIDENCE/config_update_diff.txt"
  exit 1
fi
step "done"
