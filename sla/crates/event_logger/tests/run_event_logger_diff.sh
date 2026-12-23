#!/usr/bin/env bash
# Differential run: OCaml original (lib/event_logger.ml) vs SLA port
# P2 face217 volume convergence round2: local slim
# ElValue/ElField replaces JsonB/JsonBField, json
# @import deleted (str_util + modstate only, no
# external SLA consumers, LogEvent.data /
# Delivery::Log types change, xiaomao DM 82635,
# baseline relay 82640, probe relay 82644,
# widen DM 82657); widened log_entry/publish/
# event and harness canon/trace/delivery value
# threading to & (single holders, el_clone_value
# single clone point); dump-sa 147142 -> 21222
# lines (5206884 -> 715568 B, -85.6%), probe
# 22361 (-84.8%), AGGCPY lines 17367 -> 2605,
# over5000 0 -> 0 peak jval_clone 3427 (import)
# -> el_clone_value 3176 no raise, oracle 29
# sha 8e2a38e1 double-run identical, JS jitless
# 29/29 0 diff byte-identical to before, runner
# gained oracle double-run + JS leg; GAPS
# P2-event_logger-2; native pending xiaomao bear
# SA rerun after face216, WIP not PASS.
# (sla/crates/event_logger/src/event_logger.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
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

cp lib/event_logger.ml lib/json.ml sla/crates/event_logger/tests/event_logger_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/event_logger.ml" "$WORK/event_logger_oracle.ml"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/event_logger_ocaml.txt" 2> "$EVIDENCE/event_logger_exn_evidence.txt"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/event_logger_ocaml2.txt" 2> "$EVIDENCE/event_logger_exn_evidence2.txt"
cmp "$EVIDENCE/event_logger_ocaml.txt" "$EVIDENCE/event_logger_ocaml2.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
native_run sla/crates/event_logger/tests/event_logger_harness.sla "$EVIDENCE/event_logger_sla_raw.txt" "$EVIDENCE/event_logger_sla_stderr.txt"
cat "$EVIDENCE/event_logger_sla_raw.txt" > "$EVIDENCE/event_logger_sla.txt"

if diff -u "$EVIDENCE/event_logger_ocaml.txt" "$EVIDENCE/event_logger_sla.txt" > "$EVIDENCE/event_logger_diff.txt"; then
  echo "event_logger differential: PASS ($(wc -l < "$EVIDENCE/event_logger_ocaml.txt") canonical lines, 0 diff)"
else
  echo "event_logger differential: FAIL"
  cat "$EVIDENCE/event_logger_diff.txt"
  exit 1
fi

# JS leg: dump-sa + build-js + node jitless vs oracle.
SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}" \
  timeout 300 "$SLA_TEST_SLA" --dump-sa sla/crates/event_logger/tests/event_logger_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/event_logger_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/event_logger_dump.err"; exit 1; }
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/event_logger_harness.mjs") 2> "$EVIDENCE/event_logger_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/event_logger_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/event_logger_harness.mjs" > "$EVIDENCE/event_logger_js.txt" 2> "$EVIDENCE/event_logger_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/event_logger_js.err"; exit 1; }
if diff -u "$EVIDENCE/event_logger_ocaml.txt" "$EVIDENCE/event_logger_js.txt" > "$EVIDENCE/event_logger_js_diff.txt"; then
  echo "event_logger JS differential: $(wc -l < "$EVIDENCE/event_logger_js.txt") lines, 0 diff"
else
  echo "event_logger JS differential: FAIL"; head -60 "$EVIDENCE/event_logger_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + interp + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
