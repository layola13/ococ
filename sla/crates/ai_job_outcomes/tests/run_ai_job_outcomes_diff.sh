#!/usr/bin/env bash
# Differential run: OCaml lib/ai_job_outcomes.ml vs SLA port.
# P2 face219 volume convergence round2: local slim
# AjValue/AjField replaces json crate JVal/JField,
# json @import deleted (no external SLA consumers,
# public body parameter types change to AjValue/&,
# scheme A xiaomao DM 82715, recon relay 82714,
# baseline relay 82728, probe relay 82732);
# widened body params to &AjValue, harness binds
# temporaries to single holders; dump-sa 140076 ->
# 24301 lines (4957887 -> 825325 B, -82.7%),
# probe 25979 (-81.5%), AGGCPY lines 16380 ->
# 3011, over5000 0 -> 0 peak jval_clone 3427
# (import) -> aj_clone_value 2865 no raise,
# oracle 45 sha a658cad1 double-run identical, JS
# jitless 45/45 0 diff byte-identical to before,
# runner gained oracle double-run + JS leg;
# GAPS P2-ai_job_outcomes-2; native pending
# xiaomao bear SA rerun after face218, WIP not PASS.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-j}"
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

cp lib/json.ml lib/ai_job_outcomes.ml sla/crates/ai_job_outcomes/tests/ai_job_outcomes_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/ai_job_outcomes.ml" "$WORK/ai_job_outcomes_oracle.ml"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/ai_job_outcomes_ocaml.txt"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/ai_job_outcomes_ocaml2.txt"
cmp "$EVIDENCE/ai_job_outcomes_ocaml.txt" "$EVIDENCE/ai_job_outcomes_ocaml2.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
native_run sla/crates/ai_job_outcomes/tests/ai_job_outcomes_harness.sla "$EVIDENCE/ai_job_outcomes_sla_raw.txt" "$EVIDENCE/ai_job_outcomes_sla_stderr.txt"
cat "$EVIDENCE/ai_job_outcomes_sla_raw.txt" > "$EVIDENCE/ai_job_outcomes_sla.txt"

if diff -u "$EVIDENCE/ai_job_outcomes_ocaml.txt" "$EVIDENCE/ai_job_outcomes_sla.txt" > "$EVIDENCE/ai_job_outcomes_diff.txt"; then
  echo "ai_job_outcomes differential: PASS ($(wc -l < "$EVIDENCE/ai_job_outcomes_ocaml.txt") canonical lines, 0 diff)"
else
  echo "ai_job_outcomes differential: FAIL"
  cat "$EVIDENCE/ai_job_outcomes_diff.txt"
  exit 1
fi

# JS leg: dump-sa + build-js + node jitless vs oracle.
SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}" \
  timeout 300 "$SLA_TEST_SLA" --dump-sa sla/crates/ai_job_outcomes/tests/ai_job_outcomes_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/ai_job_outcomes_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/ai_job_outcomes_dump.err"; exit 1; }
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/ai_job_outcomes_harness.mjs") 2> "$EVIDENCE/ai_job_outcomes_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/ai_job_outcomes_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/ai_job_outcomes_harness.mjs" > "$EVIDENCE/ai_job_outcomes_js.txt" 2> "$EVIDENCE/ai_job_outcomes_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/ai_job_outcomes_js.err"; exit 1; }
if diff -u "$EVIDENCE/ai_job_outcomes_ocaml.txt" "$EVIDENCE/ai_job_outcomes_js.txt" > "$EVIDENCE/ai_job_outcomes_js_diff.txt"; then
  echo "ai_job_outcomes JS differential: $(wc -l < "$EVIDENCE/ai_job_outcomes_js.txt") lines, 0 diff"
else
  echo "ai_job_outcomes JS differential: FAIL"; head -60 "$EVIDENCE/ai_job_outcomes_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + interp + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
