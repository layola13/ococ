#!/usr/bin/env bash
# Differential run: OCaml original (lib/state_group.ml) vs SLA port
# P2 face105 volume convergence: shared sg_push_*/
# h_push_* helpers at 21 push sites; dump-sa 41899
# -> 39613 lines (1500503 -> 1415710 B,
# -5.5%/-5.7%), fn-size over5000 0 -> 0 peak part1c
# 3707. Oracle 25 lines sha cb5aa990 double-run
# identical (ORACLE_ONLY); JS node --jitless 25/25
# 0 diff byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear SA
# rerun (WIP, not PASS).
# (sla/crates/state_group/src/state_group.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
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

cp lib/state_group.ml sla/crates/state_group/tests/state_group_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" "$WORK/state_group.ml" "$WORK/state_group_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/state_group_ocaml.txt" 2> "$EVIDENCE/state_group_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
native_run sla/crates/state_group/tests/state_group_harness.sla "$EVIDENCE/state_group_sla_raw.txt" "$EVIDENCE/state_group_sla_stderr.txt"
cat "$EVIDENCE/state_group_sla_raw.txt" > "$EVIDENCE/state_group_sla.txt"

if diff -u "$EVIDENCE/state_group_ocaml.txt" "$EVIDENCE/state_group_sla.txt" > "$EVIDENCE/state_group_diff.txt"; then
  echo "state_group differential: PASS ($(wc -l < "$EVIDENCE/state_group_ocaml.txt") canonical lines, 0 diff)"
else
  echo "state_group differential: FAIL"
  cat "$EVIDENCE/state_group_diff.txt"
  exit 1
fi
