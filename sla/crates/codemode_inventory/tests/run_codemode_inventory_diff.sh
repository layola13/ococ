#!/usr/bin/env bash
# Differential run: OCaml original (lib/codemode_inventory.ml) vs SLA port
# P2 face74 volume convergence: shared ci_push_*/
# h_push_* helpers at 14 push sites; dump-sa 179633
# -> 176936 lines (6376681 -> 6278969 B,
# -1.5%/-1.5%), fn-size over5000 0 -> 0 peak
# case_at_a 3791. Oracle 13 lines sha fd5273a1
# double-run identical (ORACLE_ONLY); JS node
# --jitless 13/13 0 diff byte-identical to before.
# Runner paths modernized + ORACLE_ONLY; native
# pending bear SA rerun (WIP, not PASS).
# (sla/crates/codemode_inventory/src/codemode_inventory.sla). Exit 0 iff canonical outputs are identical.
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

cp lib/json.ml lib/codemode_inventory.ml sla/crates/codemode_inventory/tests/codemode_inventory_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/codemode_inventory.ml" "$WORK/codemode_inventory_oracle.ml"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/codemode_inventory_ocaml.txt" 2> "$EVIDENCE/codemode_inventory_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
native_run sla/crates/codemode_inventory/tests/codemode_inventory_harness.sla "$EVIDENCE/codemode_inventory_sla_raw.txt" "$EVIDENCE/codemode_inventory_sla_stderr.txt"
cat "$EVIDENCE/codemode_inventory_sla_raw.txt" > "$EVIDENCE/codemode_inventory_sla.txt"

if diff -u "$EVIDENCE/codemode_inventory_ocaml.txt" "$EVIDENCE/codemode_inventory_sla.txt" > "$EVIDENCE/codemode_inventory_diff.txt"; then
  echo "codemode_inventory differential: PASS ($(wc -l < "$EVIDENCE/codemode_inventory_ocaml.txt") canonical lines, 0 diff)"
else
  echo "codemode_inventory differential: FAIL"
  cat "$EVIDENCE/codemode_inventory_diff.txt"
  exit 1
fi
