#!/usr/bin/env bash
# Differential run for the error_summary crate (C/J cases):
# P2 face102 volume convergence: shared es_push_*/
# h_push_* helpers at 21 push sites; dump-sa 61061
# -> 55630 lines (2136698 -> 1942269 B,
# -8.9%/-9.1%), fn-size over5000 0 -> 0 peak
# ms_json_deepcopy 3866. Oracle 20 lines sha
# 9513ebb2 double-run identical (ORACLE_ONLY); JS
# node --jitless 20/20 0 diff byte-identical to
# before. Runner paths modernized + ORACLE_ONLY;
# native pending bear SA rerun (WIP, not PASS).
# OCaml originals vs SLA port. The oracle compiles the original
# lib/error_summary.ml against the `json` type extracted verbatim
# from lib/message.ml (lines 64-71; the full message.ml module
# closure is a later slice). Exit 0 iff canonical outputs match.
# Env: OCAMLC, SLA_TEST_SLA, EVIDENCE (see run_model_ref_diff.sh).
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

{
  echo "(* json type extracted verbatim from lib/message.ml lines 64-71 *)"
  sed -n '64,71p' lib/message.ml
} > "$WORK/message.ml"
grep -q "type json =" "$WORK/message.ml"
grep -q "Object of (string \* json) list" "$WORK/message.ml"
cp lib/error_summary.ml sla/crates/error_summary/tests/error_summary_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" "$WORK/message.ml" "$WORK/error_summary.ml" "$WORK/error_summary_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/error_summary_ocaml.txt" 2> "$EVIDENCE/error_summary_cycle_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
native_run sla/crates/error_summary/tests/error_summary_harness.sla "$EVIDENCE/error_summary_sla_raw.txt" "$EVIDENCE/error_summary_sla_stderr.txt"
cat "$EVIDENCE/error_summary_sla_raw.txt" > "$EVIDENCE/error_summary_sla.txt"

if diff -u "$EVIDENCE/error_summary_ocaml.txt" "$EVIDENCE/error_summary_sla.txt" > "$EVIDENCE/error_summary_diff.txt"; then
  echo "error_summary differential: PASS ($(wc -l < "$EVIDENCE/error_summary_ocaml.txt") canonical lines, 0 diff)"
else
  echo "error_summary differential: FAIL"
  cat "$EVIDENCE/error_summary_diff.txt"
  exit 1
fi
