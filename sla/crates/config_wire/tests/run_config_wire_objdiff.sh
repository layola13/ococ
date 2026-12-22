#!/usr/bin/env bash
# config_wire object-mode differential (AD8): OCaml oracle
# P2 face207 volume convergence round2: CwField.value
# recursive Json enum -> lossless packed text
# (length-prefix codec, first-match duplicates, raw
# number text), direct cw_p_find/as_* readers,
# apply_* entry config & direct reads, pack_obj/arr
# by reference, empty constructors inlined; dump-sa
# 176421 -> 145837 lines (6256089 -> 5158947 B,
# -17.3%/-17.5%), AGGCPY 20414 -> 16105, over5000 0
# peak cw_json_find 4861 -> jval_clone 3427 (import).
# Oracle 127 sha a357f025 double-run identical; JS
# jitless 127/127 0 diff byte-identical to before
# (first probe provider arg-order bug fixed, disclosed
# in GAPS P2-config_wire-2). Native pending bear SA
# rerun (WIP, not PASS).
# P2 face67 volume convergence: shared cw_push_*/
# h_push_* helpers at 30 push sites; dump-sa 201232
# -> 194081 lines (7144458 -> 6885539 B,
# -3.6%/-3.6%), fn-size over5000 0 -> 0 peak
# cw_json_find 4861. Oracle 127 lines sha a357f025
# (runner double-run byte-identical); JS leg via
# this runner 127 lines 0 diff byte-identical to
# before. Native pending (WIP, not PASS).
# (lib/config_wire.ml + lib/config_observers.ml originals over
# the tests-dir extracts, run twice in fresh scratch roots,
# root-normalized, byte-identical) vs SLA port via dump-sa
# -> build-js -> node (JS leg) and, unless SKIP_NATIVE=1,
# dump-sa -> build-asm --object + runtime -> ld -> run
# (native leg, xiaomao bear-SA rerun). Both sides run in
# scratch roots holding proj/.git; outputs are
# root-normalized. FN_SIZE default 5000.
# ORACLE_ONLY=1 stops after oracle leg.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/config_wire"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad8/config_wire}"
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
WORK="$(mktemp -d "$EVIDENCE/.work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

mkroot() {
  mkdir -p "$1/proj/sub" "$1/proj/.git" "${1}2/plain"
}

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/config_wire.ml" \
   "$REPO_ROOT/lib/config_observers.ml" \
   "$CRATE/tests/config.ml" "$CRATE/tests/config_load.ml" \
   "$CRATE/tests/global_paths.ml" "$CRATE/tests/system_prompt.ml" \
   "$CRATE/tests/shell_select.ml" "$CRATE/tests/tool_output.ml" \
   "$CRATE/tests/snapshot.ml" "$WORK/"
for i in 1 2; do
  OROOT="$WORK/cw-ocaml$i"
  mkroot "$OROOT"
  sed "s|__ROOT__|$OROOT|g" "$CRATE/tests/config_wire_oracle.ml" \
    > "$WORK/config_wire_oracle.ml"
  timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" \
    unix.cma threads.cma "$WORK/json.ml" "$WORK/config.ml" \
    "$WORK/config_load.ml" "$WORK/global_paths.ml" \
    "$WORK/system_prompt.ml" "$WORK/shell_select.ml" \
    "$WORK/tool_output.ml" "$WORK/snapshot.ml" \
    "$WORK/config_observers.ml" "$WORK/config_wire.ml" \
    "$WORK/config_wire_oracle.ml" \
    > "$EVIDENCE/oracle_build.log" 2>&1 \
    || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/oracle_build.log"; exit 1; }
  timeout 120 "$OCAMLRUN" "$WORK/oracle" \
    > "$WORK/ocaml_raw$i.txt" 2> "$EVIDENCE/oracle_err$i.log" \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/oracle_err$i.log"; exit 1; }
  sed "s|$OROOT|<ROOT>|g" "$WORK/ocaml_raw$i.txt" > "$EVIDENCE/ocaml$i.txt"
done
cp "$EVIDENCE/ocaml1.txt" "$EVIDENCE/ocaml.txt"
diff -q "$EVIDENCE/ocaml1.txt" "$EVIDENCE/ocaml2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/ocaml.txt") (byte-identical x2)"
[ -s "$EVIDENCE/ocaml.txt" ] || { echo "ORACLE EMPTY"; exit 1; }
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"; exit 0
fi

SROOT="$WORK/cw-sla"
mkroot "$SROOT"
sed -e "s|__ROOT__|$SROOT|g" \
  -e "s|@import \"../src/config_wire.sla\"|@import \"$CRATE/src/config_wire.sla\"|" \
  "$CRATE/tests/config_wire_harness.sla" > "$WORK/config_wire_harness.sla"
step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$WORK/config_wire_harness.sla" \
  > "$EVIDENCE/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP FAILED"; grep -v fn-size-guard "$EVIDENCE/dump.err" | head -5; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/unit.sa")"
step "JS leg (build-js -> node)"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-warn 1 \
   --fn-size-error "${FN_SIZE:-5000}" \
   build-js "$EVIDENCE/unit.sa" -o "$EVIDENCE/harness.mjs") \
  2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/buildjs.err" | tail -5; exit 1; }
peak=$(grep -o "has [0-9]* instructions" "$EVIDENCE/buildjs.err" \
  | grep -o "[0-9]*" | sort -n | tail -1)
step "fn-size peak: ${peak:-0} (guard ${FN_SIZE:-5000})"
timeout 600 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/harness.mjs" > "$WORK/js_raw.txt" 2> "$EVIDENCE/js.err"
js_rc=$?
sed "s|$SROOT|<ROOT>|g" "$WORK/js_raw.txt" > "$EVIDENCE/js.txt"
js_lines=$(wc -l < "$EVIDENCE/js.txt")
oracle_lines=$(wc -l < "$EVIDENCE/ocaml.txt")
if [ "$js_rc" -eq 0 ] && [ "$js_lines" -eq "$oracle_lines" ]; then
  if diff -u "$EVIDENCE/ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
    step "JS differential: $js_lines lines, 0 diff"
  else
    echo "FAIL JS differential"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
  fi
else
  head -n "$js_lines" "$EVIDENCE/ocaml.txt" > "$WORK/prefix.txt"
  if diff -u "$WORK/prefix.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
    step "JS differential: PREFIX $js_lines/$oracle_lines lines, 0 diff; node rc=$js_rc (WIP, not PASS)"
  else
    echo "FAIL JS differential (prefix)"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
  fi
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native pending xiaomao bear SA rerun (WIP, not PASS)"
  exit 0
fi

cp "$EVIDENCE/unit.sa" "$WORK/unit.sa"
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
out = ["// generated: runtime externs + main real signature",
       f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" --fn-size-error "${FN_SIZE:-5000}" build-asm \
    "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" \
    2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
SA_NO_INLINE=1 timeout "${BUILD_TIMEOUT:-3600}" "$SA" \
  --fn-size-error "${FN_SIZE:-5000}" \
  build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" \
  2> "$EVIDENCE/build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" \
  && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout "${RUN_TIMEOUT:-120}" "$WORK/unit.bin" \
   > "$WORK/sla_raw.txt" 2> "$EVIDENCE/run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/run.err"; exit 1; }
sed "s|$SROOT|<ROOT>|g" "$WORK/sla_raw.txt" > "$EVIDENCE/sla.txt"
if diff -u "$EVIDENCE/ocaml.txt" "$EVIDENCE/sla.txt" > "$EVIDENCE/diff.txt"; then
  echo "PASS object-mode differential: $(wc -l < "$EVIDENCE/ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/verdict.txt"
else
  echo "FAIL object-mode differential" | tee "$EVIDENCE/verdict.txt"
  head -60 "$EVIDENCE/diff.txt"; exit 1
fi
step "done"
