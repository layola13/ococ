#!/usr/bin/env bash
# Differential run: OCaml stdlib Filename/String vs SLA provider_env.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs}"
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

cp lib/model_ref.ml lib/provider_env.ml sla/crates/provider_env/tests/provider_env_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" "$WORK/model_ref.ml" "$WORK/provider_env.ml" "$WORK/provider_env_oracle.ml"
OCOC_PE1=val OCOC_PE2= "$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/provider_env_ocaml.txt"

native_run sla/crates/provider_env/tests/provider_env_harness.sla "$EVIDENCE/provider_env_sla_raw.txt" "$EVIDENCE/provider_env_sla_stderr.txt" OCOC_PE1=val OCOC_PE2=
cat "$EVIDENCE/provider_env_sla_raw.txt" > "$EVIDENCE/provider_env_sla.txt"

if diff -u "$EVIDENCE/provider_env_ocaml.txt" "$EVIDENCE/provider_env_sla.txt" > "$EVIDENCE/provider_env_diff.txt"; then
  echo "provider_env differential: PASS ($(wc -l < "$EVIDENCE/provider_env_ocaml.txt") canonical lines, 0 diff)"
else
  echo "provider_env differential: FAIL"
  cat "$EVIDENCE/provider_env_diff.txt"
  exit 1
fi
