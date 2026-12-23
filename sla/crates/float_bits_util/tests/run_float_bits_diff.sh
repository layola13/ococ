#!/usr/bin/env bash
# Differential run for the float_bits_util crate: OCaml
# Int64.bits_of_float/float_of_bits vs SLA f64_to_bits/
# f64_from_bits. Exit 0 iff canonical outputs are identical.
# Env: OCAMLC, SLA_TEST_SLA, EVIDENCE (see model_ref runner).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs}"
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

cp sla/crates/float_bits_util/tests/float_bits_oracle.ml "$WORK/"
"$OCAMLC" -o "$WORK/oracle" "$WORK/float_bits_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/float_bits_ocaml.txt"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi

native_run sla/crates/float_bits_util/tests/float_bits_harness.sla "$EVIDENCE/float_bits_sla_raw.txt" "$EVIDENCE/float_bits_sla_stderr.txt"
cat "$EVIDENCE/float_bits_sla_raw.txt" > "$EVIDENCE/float_bits_sla.txt"

if diff -u "$EVIDENCE/float_bits_ocaml.txt" "$EVIDENCE/float_bits_sla.txt" > "$EVIDENCE/float_bits_diff.txt"; then
  echo "float_bits differential: PASS ($(wc -l < "$EVIDENCE/float_bits_ocaml.txt") canonical lines, 0 diff)"
else
  echo "float_bits differential: FAIL"
  cat "$EVIDENCE/float_bits_diff.txt"
  exit 1
fi
