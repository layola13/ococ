#!/usr/bin/env bash
# Differential run: OCaml lib/shell_result.ml vs SLA port.
# P2 face224 volume convergence round2: local slim
# SrValue/SrPair replace JsonE/JsonEPair, json
# @import deleted (external consumers
# form_elicitation/session/sqlite_store only use
# sr_g6, signature unchanged; sr_metadata/
# sr_background_metadata/SrNotification.metadata
# types change JsonEPair -> SrPair, scheme A
# xiaomao DM 82914, recon relay 82910, probe relay
# 82924); widened metadata Vec threading to &
# in-place, harness canon/meta_s & single holders;
# dump-sa 145061 -> 13772 lines (5138148 ->
# 467054 B, -90.5%), probe 20496 (-85.9%), AGGCPY
# lines 16569 -> 1151, over5000 0 -> 0 peak
# jval_clone 3427 (import) -> main 2058 no raise,
# oracle 59 sha ce6a0a9c double-run identical, JS
# jitless 59/59 0 diff byte-identical to before,
# runner gained oracle double-run + JS leg; GAPS
# P2-shell_result-2; native pending xiaomao bear SA
# rerun after face223, WIP not PASS.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-n}"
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

cp lib/json.ml lib/shell_result.ml sla/crates/shell_result/tests/shell_result_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/shell_result.ml" "$WORK/shell_result_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/shell_result_ocaml.txt"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/shell_result_ocaml2.txt"
cmp "$EVIDENCE/shell_result_ocaml.txt" "$EVIDENCE/shell_result_ocaml2.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi

# JS leg: dump-sa + build-js + node --jitless vs oracle.
SA_BIN="${SA_BIN:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
SA_STD_PATH="$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local" \
  "$SLA_TEST_SLA" --dump-sa sla/crates/shell_result/tests/shell_result_harness.sla \
  > "$WORK/shell_result_unit.sa" 2> "$EVIDENCE/shell_result_dump_stderr.txt"
( ulimit -s unlimited
  SA_STD_PATH="$HOME/workspace/sci" SA_MAX_SOURCE_BYTES=536870912 \
  "$SA_BIN" --fn-size-warn 1 --fn-size-error 5000 build-js \
    "$WORK/shell_result_unit.sa" -o "$WORK/shell_result_harness.mjs" ) \
  2> "$EVIDENCE/shell_result_buildjs_stderr.txt"
node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$WORK/shell_result_harness.mjs" > "$EVIDENCE/shell_result_js.txt" \
  2> "$EVIDENCE/shell_result_js_stderr.txt"
if diff -u "$EVIDENCE/shell_result_ocaml.txt" "$EVIDENCE/shell_result_js.txt" > "$EVIDENCE/shell_result_js_diff.txt"; then
  echo "shell_result JS: PASS ($(wc -l < "$EVIDENCE/shell_result_js.txt") lines, 0 diff)"
else
  echo "shell_result JS: FAIL"
  cat "$EVIDENCE/shell_result_js_diff.txt"
  exit 1
fi

if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE done"; exit 0; fi
native_run sla/crates/shell_result/tests/shell_result_harness.sla "$EVIDENCE/shell_result_sla_raw.txt" "$EVIDENCE/shell_result_sla_stderr.txt"
cat "$EVIDENCE/shell_result_sla_raw.txt" > "$EVIDENCE/shell_result_sla.txt"

if diff -u "$EVIDENCE/shell_result_ocaml.txt" "$EVIDENCE/shell_result_sla.txt" > "$EVIDENCE/shell_result_diff.txt"; then
  echo "shell_result differential: PASS ($(wc -l < "$EVIDENCE/shell_result_ocaml.txt") canonical lines, 0 diff)"
else
  echo "shell_result differential: FAIL"
  cat "$EVIDENCE/shell_result_diff.txt"
  exit 1
fi
