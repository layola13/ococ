#!/usr/bin/env bash
# Differential run: OCaml original (lib/managed_policy.ml) vs SLA port
# (sla/crates/managed_policy/src/managed_policy.sla). Exit 0 iff canonical outputs are identical.
# Oracle deps: lib/json.ml original; permission.ml/config.ml/
# config_load.ml/credential.ml are the mechanical extracts in
# this tests dir (see their headers).
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml/stublibs}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/goals/goal/hidden_files/ocaml-sci-sla-59527-s4b3clean/_build/default/test/test_sla.exe}"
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

cp lib/managed_policy.ml lib/json.ml sla/crates/managed_policy/tests/managed_policy_oracle.ml sla/crates/managed_policy/tests/permission.ml sla/crates/managed_policy/tests/config.ml sla/crates/managed_policy/tests/config_load.ml sla/crates/managed_policy/tests/credential.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/permission.ml" "$WORK/config.ml" "$WORK/config_load.ml" "$WORK/credential.ml" "$WORK/managed_policy.ml" "$WORK/managed_policy_oracle.ml"
"$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/managed_policy_ocaml.txt" 2> "$EVIDENCE/managed_policy_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
native_run sla/crates/managed_policy/tests/managed_policy_harness.sla "$EVIDENCE/managed_policy_sla_raw.txt" "$EVIDENCE/managed_policy_sla_stderr.txt"
cat "$EVIDENCE/managed_policy_sla_raw.txt" > "$EVIDENCE/managed_policy_sla.txt"

if diff -u "$EVIDENCE/managed_policy_ocaml.txt" "$EVIDENCE/managed_policy_sla.txt" > "$EVIDENCE/managed_policy_diff.txt"; then
  echo "managed_policy differential: PASS ($(wc -l < "$EVIDENCE/managed_policy_ocaml.txt") canonical lines, 0 diff)"
else
  echo "managed_policy differential: FAIL"
  cat "$EVIDENCE/managed_policy_diff.txt"
  exit 1
fi
