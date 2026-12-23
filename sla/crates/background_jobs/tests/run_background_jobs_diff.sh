#!/usr/bin/env bash
# Differential: OCaml oracle (real lib/background_jobs.ml +
# lib/json.ml) vs SLA harness. JS leg runs the whole
# harness; the interp leg keeps the two halves (s01-s18,
# s19-s36) with registry state dumped by part A and
# reconstructed by generated code in part B.
# P2 face204 volume convergence round2: BjRegistry
# value threading -> & in place, outcome carriers drop
# the registry field (Register/List/Find/Watch/
# Background carriers deleted), harness s01-s36 single
# holder & chain (probe 126700 -> 12945, -89.8%);
# widened peek index direct reads in job_s head/tail
# (bj_peek/bj_peek_extra deleted), split harness A/B
# synced to the & API. Final dump-sa 126700 -> 12783
# lines (4616564 -> 432556 B, -89.9%), AGGCPY lines
# 4900 -> 365, over5000 0 -> 0 peak bj_create 963
# no raise. Oracle 75 sha 9d666597 double-run
# identical; JS node --jitless --stack-size=8000
# @fn-size-error 5000 75/75 0 diff byte-identical to
# oracle and before. Runner gained oracle double-run
# + JS leg + SKIP_NATIVE; native pending bear SA
# rerun (WIP, not PASS).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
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

cp lib/json.ml lib/background_jobs.ml "$WORK/"
cp sla/crates/background_jobs/tests/background_jobs_oracle.ml "$WORK/oracle.ml"
(cd "$WORK" && "$OCAMLC" -thread -I "$OCAMLLIB" unix.cma threads.cma json.ml background_jobs.ml oracle.ml -o oracle)
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/background_jobs_ocaml.txt"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/background_jobs_ocaml2.txt"
cmp "$EVIDENCE/background_jobs_ocaml.txt" "$EVIDENCE/background_jobs_ocaml2.txt" || { echo "ORACLE DOUBLE-RUN DIFF"; exit 1; }
echo "oracle double-run byte-identical: $(wc -l < "$EVIDENCE/background_jobs_ocaml.txt") lines"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
timeout 120 "$SLA_TEST_SLA" --dump-sa sla/crates/background_jobs/tests/background_jobs_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/background_jobs_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/background_jobs_dump.err"; exit 1; }
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/background_jobs_harness.mjs") 2> "$EVIDENCE/background_jobs_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/background_jobs_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/background_jobs_harness.mjs" > "$EVIDENCE/background_jobs_js.txt" 2> "$EVIDENCE/background_jobs_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/background_jobs_js.err"; exit 1; }
if diff -u "$EVIDENCE/background_jobs_ocaml.txt" "$EVIDENCE/background_jobs_js.txt" > "$EVIDENCE/background_jobs_js_diff.txt"; then
  echo "JS differential: $(wc -l < "$EVIDENCE/background_jobs_js.txt") lines, 0 diff"
else
  echo "FAIL background_jobs JS differential"; head -60 "$EVIDENCE/background_jobs_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi

decode() {
cat "$1" > "$2"
}

native_run sla/crates/background_jobs/tests/background_jobs_harness_a.sla "$EVIDENCE/background_jobs_sla_raw_a.txt" "$EVIDENCE/background_jobs_sla_stderr.txt"
decode "$EVIDENCE/background_jobs_sla_raw_a.txt" "$EVIDENCE/background_jobs_sla_a_full.txt"
python3 sla/crates/background_jobs/tests/bj_codegen.py \
  "$EVIDENCE/background_jobs_sla_a_full.txt" \
  "$EVIDENCE/background_jobs_sla_a.txt" \
  sla/crates/background_jobs/tests/background_jobs_harness_b.sla \
  "$WORK/background_jobs_harness_b_gen.sla"
cp "$WORK/background_jobs_harness_b_gen.sla" sla/crates/background_jobs/tests/background_jobs_harness_b_gen.sla
native_run sla/crates/background_jobs/tests/background_jobs_harness_b_gen.sla "$EVIDENCE/background_jobs_sla_raw_b.txt" "$EVIDENCE/background_jobs_sla_stderr.txt"
decode "$EVIDENCE/background_jobs_sla_raw_b.txt" "$EVIDENCE/background_jobs_sla_b.txt"
cat "$EVIDENCE/background_jobs_sla_a.txt" "$EVIDENCE/background_jobs_sla_b.txt" > "$EVIDENCE/background_jobs_sla.txt"
if diff -u "$EVIDENCE/background_jobs_ocaml.txt" "$EVIDENCE/background_jobs_sla.txt" > "$EVIDENCE/background_jobs_diff.txt"; then
  echo "PASS background_jobs ($(wc -l < "$EVIDENCE/background_jobs_ocaml.txt") canonical lines)"
else
  echo "FAIL background_jobs"; head -80 "$EVIDENCE/background_jobs_diff.txt"; exit 1
fi
