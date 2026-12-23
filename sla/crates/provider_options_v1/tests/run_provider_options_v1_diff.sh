#!/usr/bin/env bash
# Differential run: OCaml lib/provider_options_v1.ml vs SLA
# provider_options_v1.
# P2 face214 volume convergence round2 (scheme A, xiaomao
# DM 82540): local slim recursive PoValue{PNull,PBool,
# PNum(Str),PStr(Str),PArr(Vec<PoValue>),PObj(Vec<PoField>)}/PoField
# replaces JVal/JField; json @import deleted (str_util only;
# no external SLA consumers; public result field types
# change accordingly). Entry order/duplicate keys kept,
# headers/body assoc first-match, non-object overlay -> None,
# headers non-string values skipped, compatible empty body
# -> None. Widened entries/overlay/assoc (index) and harness
# dump/canon/push value threading -> & (single holders).
# dump-sa 153421 -> 25650 lines (5436239 -> 872168 B,
# -83.3%), probe 31521 (-79.5%), AGGCPY lines 17932 ->
# 2923, fn-size over5000 0 -> 0 peak main 3506 ->
# provider_options_provider 3526 no raise. Oracle 22 lines
# sha db508bb7 double-run identical; JS node --jitless
# --stack-size=8000 @fn-size-error 5000 22/22 0 diff
# byte-identical to oracle and before. Runner gained oracle
# double-run + JS leg; native pending bear SA rerun by
# xiaomao (WIP, not PASS).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-c}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# native leg (xiaomao ruling 85891): dump-sa -> build-asm -> as/ld -> run;
# exit code is the native process code. No interp leg anywhere.
NATIVE_SEQ=0
native_run() {
  # usage: native_run <harness> <stdout> <stderr> [VAR=value ...]
  local harness="$1" out="$2" err="$3"; shift 3
  NATIVE_SEQ=$((NATIVE_SEQ+1))
  local base="$WORK/native_$NATIVE_SEQ"
  timeout 300 "${SLA_TEST_SLA:-${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}}" --dump-sa "$harness" > "$base.sa" 2> "$err.dump" || { echo "DUMP FAILED $harness"; tail -5 "$err.dump"; return 1; }
  (ulimit -s unlimited; SA_NO_INLINE=1 SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci_local}" timeout 900 "${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}" --fn-size-error "${FN_SIZE:-5000}" build-asm "$base.sa" -o "$base.s") > "$err.buildasm" 2>&1 || { echo "BUILD-ASM FAILED $harness"; tail -5 "$err.buildasm"; return 1; }
  timeout 300 as "$base.s" -o "$base.o" 2> "$err.as" || { echo "AS FAILED $harness"; tail -5 "$err.as"; return 1; }
  timeout 120 ld "$base.o" -o "$base" -lc -lm -lpthread --dynamic-linker /lib64/ld-linux-x86-64.so.2 2> "$err.ld" || { echo "LD FAILED $harness"; tail -5 "$err.ld"; return 1; }
  env "$@" timeout 300 "$base" > "$out" 2> "$err"
}

cp lib/json.ml lib/provider_options_v1.ml sla/crates/provider_options_v1/tests/provider_options_v1_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/provider_options_v1.ml" "$WORK/provider_options_v1_oracle.ml"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/provider_options_v1_ocaml.txt"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/provider_options_v1_ocaml2.txt"
cmp "$EVIDENCE/provider_options_v1_ocaml.txt" "$EVIDENCE/provider_options_v1_ocaml2.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
native_run sla/crates/provider_options_v1/tests/provider_options_v1_harness.sla "$EVIDENCE/provider_options_v1_sla_raw.txt" "$EVIDENCE/provider_options_v1_sla_stderr.txt"
cat "$EVIDENCE/provider_options_v1_sla_raw.txt" > "$EVIDENCE/provider_options_v1_sla.txt"

if diff -u "$EVIDENCE/provider_options_v1_ocaml.txt" "$EVIDENCE/provider_options_v1_sla.txt" > "$EVIDENCE/provider_options_v1_diff.txt"; then
  echo "provider_options_v1 differential: PASS ($(wc -l < "$EVIDENCE/provider_options_v1_ocaml.txt") canonical lines, 0 diff)"
else
  echo "provider_options_v1 differential: FAIL"
  cat "$EVIDENCE/provider_options_v1_diff.txt"
  exit 1
fi

# JS leg: dump-sa + build-js + node jitless vs oracle.
SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}" \
  timeout 300 "$SLA_TEST_SLA" --dump-sa sla/crates/provider_options_v1/tests/provider_options_v1_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/provider_options_v1_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/provider_options_v1_dump.err"; exit 1; }
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/provider_options_v1_harness.mjs") 2> "$EVIDENCE/provider_options_v1_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/provider_options_v1_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/provider_options_v1_harness.mjs" > "$EVIDENCE/provider_options_v1_js.txt" 2> "$EVIDENCE/provider_options_v1_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/provider_options_v1_js.err"; exit 1; }
if diff -u "$EVIDENCE/provider_options_v1_ocaml.txt" "$EVIDENCE/provider_options_v1_js.txt" > "$EVIDENCE/provider_options_v1_js_diff.txt"; then
  echo "provider_options_v1 JS differential: $(wc -l < "$EVIDENCE/provider_options_v1_js.txt") lines, 0 diff"
else
  echo "provider_options_v1 JS differential: FAIL"; head -60 "$EVIDENCE/provider_options_v1_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + interp + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
