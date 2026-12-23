#!/usr/bin/env bash
# P2 face115 volume convergence: shared pe_*/h_*
# helpers; dump-sa 17140 -> 16134 lines
# (567975 -> 532622 B, -5.9%/-6.2%), fn-size
# over5000 0 -> 0 peak 949 -> 719. Oracle 58
# lines sha 46577fe0 double-run identical
# (ORACLE_ONLY); JS node --jitless 58/58 0 diff
# byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear
# SA rerun (WIP, not PASS).
# Differential run: OCaml original (lib/private_executable.ml) vs
# SLA port (sla/crates/private_executable/src/private_executable.sla).
# Both sides run the same filesystem scenarios in their own
# scratch root; outputs are root-normalized, and the runner
# appends a tree/mode/sha256 listing of each scratch root.
# The oracle's Provider_bedrock face is the mechanical extract
# in sla/crates/server_auth/tests/provider_bedrock.ml (lines
# 47-186 of lib/provider_bedrock.ml), the same extract the
# server_auth differential uses.
# Env: OCAMLC, SLA_TEST_SLA, EVIDENCE (see run_model_ref_diff.sh).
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

OROOT="$WORK/pe-ocaml"
SROOT="$WORK/pe-sla"
mkdir -p "$OROOT" "$SROOT"

cp lib/private_executable.ml sla/crates/server_auth/tests/provider_bedrock.ml "$WORK/"
sed "s|__ROOT__|$OROOT|g" sla/crates/private_executable/tests/private_executable_oracle.ml > "$WORK/private_executable_oracle.ml"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/provider_bedrock.ml" "$WORK/private_executable.ml" "$WORK/private_executable_oracle.ml"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/private_executable_ocaml_raw.txt" 2> "$EVIDENCE/private_executable_exn_evidence.txt"

sed -e "s|__ROOT__|$SROOT|g" -e "s|@import \"../src/private_executable.sla\"|@import \"$PWD/sla/crates/private_executable/src/private_executable.sla\"|" sla/crates/private_executable/tests/private_executable_harness.sla > "$WORK/private_executable_harness.sla"
native_run "$WORK/private_executable_harness.sla" "$EVIDENCE/private_executable_sla_raw.txt" "$EVIDENCE/private_executable_sla_stderr.txt"
cat "$EVIDENCE/private_executable_sla_raw.txt" > "$EVIDENCE/private_executable_sla_decoded.txt"

listing() {
  local base="$1"
  (cd "$WORK" && find "$(basename "$base")"* -printf '%y %m %p\n' 2>/dev/null | sort -k3 \
    | sed "s|$(basename "$base")|<ROOT>|g")
  (cd "$WORK" && find "$(basename "$base")"* -type f -exec sha256sum {} + 2>/dev/null \
    | sed "s|$(basename "$base")|<ROOT>|g" | sort -k2)
}

sed "s|$OROOT|<ROOT>|g" "$EVIDENCE/private_executable_ocaml_raw.txt" > "$EVIDENCE/private_executable_ocaml.txt"
sed "s|$SROOT|<ROOT>|g" "$EVIDENCE/private_executable_sla_decoded.txt" > "$EVIDENCE/private_executable_sla.txt"
listing "$OROOT" >> "$EVIDENCE/private_executable_ocaml.txt"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
listing "$SROOT" >> "$EVIDENCE/private_executable_sla.txt"

if diff -u "$EVIDENCE/private_executable_ocaml.txt" "$EVIDENCE/private_executable_sla.txt" > "$EVIDENCE/private_executable_diff.txt"; then
  echo "private_executable differential: PASS ($(wc -l < "$EVIDENCE/private_executable_ocaml.txt") canonical lines, 0 diff)"
else
  echo "private_executable differential: FAIL"
  cat "$EVIDENCE/private_executable_diff.txt"
  exit 1
fi
