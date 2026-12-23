#!/usr/bin/env bash
# Differential run: OCaml original (lib/media_limit_wire.ml) vs SLA port
# (sla/crates/media_limit_wire/src/media_limit_wire.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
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

cp lib/media_limit_wire.ml lib/media_limit.ml lib/mime.ml sla/crates/media_limit_wire/tests/media_limit_wire_oracle.ml sla/crates/media_limit_wire/tests/message_stub.ml "$WORK/"
cp "$WORK/message_stub.ml" "$WORK/message.ml"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/message.ml" "$WORK/mime.ml" "$WORK/media_limit.ml" "$WORK/media_limit_wire.ml" "$WORK/media_limit_wire_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/media_limit_wire_ocaml.txt" 2> "$EVIDENCE/media_limit_wire_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
native_run sla/crates/media_limit_wire/tests/media_limit_wire_harness.sla "$EVIDENCE/media_limit_wire_sla_raw.txt" "$EVIDENCE/media_limit_wire_sla_stderr.txt"
cat "$EVIDENCE/media_limit_wire_sla_raw.txt" > "$EVIDENCE/media_limit_wire_sla.txt"

grep -v "^BH-EVIDENCE" "$EVIDENCE/media_limit_wire_ocaml.txt" > "$EVIDENCE/media_limit_wire_ocaml_diffable.txt"
if diff -u "$EVIDENCE/media_limit_wire_ocaml_diffable.txt" "$EVIDENCE/media_limit_wire_sla.txt" > "$EVIDENCE/media_limit_wire_diff.txt"; then
  echo "media_limit_wire differential: PASS ($(wc -l < "$EVIDENCE/media_limit_wire_ocaml_diffable.txt") canonical lines, 0 diff; BH-EVIDENCE line is G36 service evidence)"
else
  echo "media_limit_wire differential: FAIL"
  cat "$EVIDENCE/media_limit_wire_diff.txt"
  exit 1
fi
