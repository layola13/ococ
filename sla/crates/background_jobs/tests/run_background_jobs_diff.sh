#!/usr/bin/env bash
# Differential: OCaml oracle (real lib/background_jobs.ml +
# lib/json.ml) vs SLA harness via native leg (dump-sa/build-asm/as/ld).
# The SLA harness runs in two halves (s01-s18, s19-s36) with the
# registry state dumped by part A and reconstructed by generated
# code in part B, so each test_sla run stays short.
# Canonical line comparison; PASS only on 0 diff.
set -u
cd "$(dirname "$0")/../../../.."
ROOT="$PWD"
TOOLCHAIN="${TOOLCHAIN:-$HOME/workspace/toolchain-ocaml-4.14.1}"
OCAMLC="${OCAMLC:-$TOOLCHAIN/root/usr/bin/ocamlc.opt}"
OCAMLLIB="${OCAMLLIB:-$TOOLCHAIN/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$TOOLCHAIN/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs}"
export OCAMLLIB
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/goals/goal/hidden_files/ocaml-sci-sla-59527-s4b3clean/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-port-o-evidence}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d /tmp/background_jobs-diff.XXXXXX)"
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
(cd "$WORK" && "$OCAMLC" -thread -I "$OCAMLLIB" unix.cma threads.cma json.ml background_jobs.ml oracle.ml -o oracle 2> oracle_build.log) || {
  echo "ORACLE BUILD FAIL"; cat "$WORK/oracle_build.log"; exit 1; }
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/background_jobs_ocaml.txt" 2> "$EVIDENCE/background_jobs_oracle_stderr.txt" || {
  echo "ORACLE RUN FAIL"; cat "$EVIDENCE/background_jobs_oracle_stderr.txt"; exit 1; }

decode() {
cat "$1" > "$2"
}

native_run sla/crates/background_jobs/tests/background_jobs_harness_a.sla "$EVIDENCE/background_jobs_sla_raw_a.txt" "$EVIDENCE/background_jobs_sla_stderr.txt"
decode "$EVIDENCE/background_jobs_sla_raw_a.txt" "$EVIDENCE/background_jobs_sla_a_full.txt"
python3 sla/crates/background_jobs/tests/bj_codegen.py \
  "$EVIDENCE/background_jobs_sla_a_full.txt" \
  "$EVIDENCE/background_jobs_sla_a.txt" \
  sla/crates/background_jobs/tests/background_jobs_harness_b.sla \
  "$WORK/background_jobs_harness_b_gen.sla" || { echo "CODEGEN FAIL"; exit 1; }
cp "$WORK/background_jobs_harness_b_gen.sla" "$EVIDENCE/background_jobs_harness_b_gen.sla"

# --- SLA arm, part B (s19-s36 from reconstructed state) ---
cp "$WORK/background_jobs_harness_b_gen.sla" sla/crates/background_jobs/tests/background_jobs_harness_b_gen.sla
native_run sla/crates/background_jobs/tests/background_jobs_harness_b_gen.sla "$EVIDENCE/background_jobs_sla_raw_b.txt" "$EVIDENCE/background_jobs_sla_stderr.txt"
decode "$EVIDENCE/background_jobs_sla_raw_b.txt" "$EVIDENCE/background_jobs_sla_b.txt"
cat "$EVIDENCE/background_jobs_sla_a.txt" "$EVIDENCE/background_jobs_sla_b.txt" > "$EVIDENCE/background_jobs_sla.txt"
cat "$EVIDENCE/background_jobs_sla_raw_a.txt" "$EVIDENCE/background_jobs_sla_raw_b.txt" > "$EVIDENCE/background_jobs_sla_raw.txt"

if diff -u "$EVIDENCE/background_jobs_ocaml.txt" "$EVIDENCE/background_jobs_sla.txt" > "$EVIDENCE/background_jobs_diff.txt"; then
  echo "PASS background_jobs ($(wc -l < "$EVIDENCE/background_jobs_ocaml.txt") canonical lines)"
else
  echo "FAIL background_jobs"; head -80 "$EVIDENCE/background_jobs_diff.txt"; exit 1
fi
