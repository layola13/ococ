#!/usr/bin/env bash
# Differential run: OCaml original (lib/npm_config.ml) vs SLA port
# P2 face210 volume convergence round2: local slim enum
# NpmValue{Null,Bool,Text,Array} replaces imported JsonValue
# (only those variants ever constructed, no external SLA
# consumers; public-surface change approved xiaomao DM 82408),
# json @import -> str_util, entries Vec value threading ->
# &/out-param in place, lookup/registry/config_canon by ref;
# dump-sa 154389 -> 7344 lines (5469191 -> 244210 B, -95.2%),
# probe 9391 (-93.9%), AGGCPY lines 18298 -> 604, fn-size
# over5000 0 -> 0 peak jval_clone 3427 (import) ->
# npm_config_apply_line 764 no raise. Oracle 17 lines sha
# 868dbdb0 double-run identical; JS node --jitless
# --stack-size=8000 @fn-size-error 5000 17/17 0 diff
# byte-identical to oracle and before. Runner gained oracle
# double-run + JS leg + SKIP_NATIVE; native pending bear SA
# rerun (WIP, not PASS).
# (sla/crates/npm_config/src/npm_config.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci}"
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

cp lib/json.ml lib/npm_config.ml sla/crates/npm_config/tests/npm_config_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/npm_config.ml" "$WORK/npm_config_oracle.ml"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/npm_config_ocaml.txt" 2> "$EVIDENCE/npm_config_exn_evidence.txt"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/npm_config_ocaml2.txt" 2>> "$EVIDENCE/npm_config_exn_evidence.txt"
cmp "$EVIDENCE/npm_config_ocaml.txt" "$EVIDENCE/npm_config_ocaml2.txt" || { echo "ORACLE DOUBLE-RUN DIFF"; exit 1; }
echo "oracle double-run byte-identical: $(wc -l < "$EVIDENCE/npm_config_ocaml.txt") lines"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
timeout 120 "$SLA_TEST_SLA" --dump-sa sla/crates/npm_config/tests/npm_config_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/npm_config_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/npm_config_dump.err"; exit 1; }
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/npm_config_harness.mjs") 2> "$EVIDENCE/npm_config_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/npm_config_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/npm_config_harness.mjs" > "$EVIDENCE/npm_config_js.txt" 2> "$EVIDENCE/npm_config_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/npm_config_js.err"; exit 1; }
if diff -u "$EVIDENCE/npm_config_ocaml.txt" "$EVIDENCE/npm_config_js.txt" > "$EVIDENCE/npm_config_js_diff.txt"; then
  echo "JS differential: $(wc -l < "$EVIDENCE/npm_config_js.txt") lines, 0 diff"
else
  echo "FAIL npm_config JS differential"; head -60 "$EVIDENCE/npm_config_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
native_run sla/crates/npm_config/tests/npm_config_harness.sla "$EVIDENCE/npm_config_sla_raw.txt" "$EVIDENCE/npm_config_sla_stderr.txt"
cat "$EVIDENCE/npm_config_sla_raw.txt" > "$EVIDENCE/npm_config_sla.txt"

if diff -u "$EVIDENCE/npm_config_ocaml.txt" "$EVIDENCE/npm_config_sla.txt" > "$EVIDENCE/npm_config_diff.txt"; then
  echo "npm_config differential: PASS ($(wc -l < "$EVIDENCE/npm_config_ocaml.txt") canonical lines, 0 diff)"
else
  echo "npm_config differential: FAIL"
  cat "$EVIDENCE/npm_config_diff.txt"
  exit 1
fi
