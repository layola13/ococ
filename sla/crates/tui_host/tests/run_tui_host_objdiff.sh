#!/usr/bin/env bash
# tui_host differential: oracle double-run + dump-sa + JS leg.
# WIP: native build-asm rerun pending xiaomao/bear serial queue;
# SKIP_NATIVE=1 stops after oracle+dump+JS evidence.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tui_host"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/tui-host}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci_local}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
step() { echo "[$(date +%T)] $1"; }
step "build oracle"
timeout 120 "$OCAMLC" -o "$WORK/oracle" "$CRATE/tests/tui_host_oracle.ml" \
  > "$EVIDENCE/oracle_build.log" 2>&1 || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle1.txt" 2> "$EVIDENCE/oracle_err.log" || exit 1
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle2.txt" 2>> "$EVIDENCE/oracle_err.log" || exit 1
cmp "$EVIDENCE/oracle1.txt" "$EVIDENCE/oracle2.txt" || { echo "ORACLE DOUBLE-RUN DIFF"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/oracle1.txt") double-run identical"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY stop (WIP)"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/tui_host_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP FAILED"; tail -20 "$EVIDENCE/dump.err"; exit 1; }
cp "$WORK/unit.sa" "$EVIDENCE/unit.sa"
step "dump-sa lines: $(wc -l < "$WORK/unit.sa")"
step "build-js + node jitless"
(ulimit -s unlimited; timeout 120 "$SA" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$WORK/harness.mjs") \
  > "$EVIDENCE/buildjs.log" 2>&1 \
  || { echo "BUILD-JS FAILED"; tail -20 "$EVIDENCE/buildjs.log"; exit 1; }
timeout 120 node --jitless --stack-size=8000 "$WORK/harness.mjs" \
  > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err" \
  || { echo "JS RUN FAILED"; tail -20 "$EVIDENCE/js.err"; exit 1; }
if cmp -s "$EVIDENCE/oracle1.txt" "$EVIDENCE/js.txt"; then
  step "JS 0 diff vs oracle ($(wc -l < "$EVIDENCE/js.txt") lines)"
else
  diff "$EVIDENCE/oracle1.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt" || true
  echo "JS DIFF (see js_diff.txt)"; head -20 "$EVIDENCE/js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE rc0 (WIP, native pending serial rerun)"; exit 0; fi
echo "native leg not wired locally; rerun via xiaomao/bear serial queue"
exit 0
