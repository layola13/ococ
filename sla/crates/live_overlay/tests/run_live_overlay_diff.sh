#!/usr/bin/env bash
# Differential run: OCaml original (lib/live_overlay.ml) vs SLA port
# P2 face93 volume convergence: shared lo_push_*/
# h_push_* helpers at 53 push sites; dump-sa 143461
# -> 131612 lines (5134465 -> 4698653 B,
# -8.3%/-8.5%), fn-size over5000 0 -> 0 peak
# lo_push_running 4436. Oracle 38 lines sha
# 895cea3c double-run identical (ORACLE_ONLY); JS
# node --jitless 38/38 0 diff byte-identical to
# before. Runner paths modernized + ORACLE_ONLY;
# native pending bear SA rerun (WIP, not PASS).
# (sla/crates/live_overlay/src/live_overlay.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs}"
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

cp lib/message.ml lib/live_overlay.ml sla/crates/live_overlay/tests/live_overlay_oracle.ml "$WORK/"
"$OCAMLC" -thread unix.cma threads.cma -I "$WORK" -o "$WORK/oracle" "$WORK/message.ml" "$WORK/live_overlay.ml" "$WORK/live_overlay_oracle.ml"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/live_overlay_ocaml.txt" 2> "$EVIDENCE/live_overlay_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
native_run sla/crates/live_overlay/tests/live_overlay_harness.sla "$EVIDENCE/live_overlay_sla_raw.txt" "$EVIDENCE/live_overlay_sla_stderr.txt"
cat "$EVIDENCE/live_overlay_sla_raw.txt" > "$EVIDENCE/live_overlay_sla.txt"

if diff -u "$EVIDENCE/live_overlay_ocaml.txt" "$EVIDENCE/live_overlay_sla.txt" > "$EVIDENCE/live_overlay_diff.txt"; then
  echo "live_overlay differential: PASS ($(wc -l < "$EVIDENCE/live_overlay_ocaml.txt") canonical lines, 0 diff)"
else
  echo "live_overlay differential: FAIL"
  cat "$EVIDENCE/live_overlay_diff.txt"
  exit 1
fi
