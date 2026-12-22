#!/usr/bin/env bash
# goal_wire object-mode differential: oracle (lib/json.ml +
# lib/message.ml + lib/goal.ml + lib/session.ml + stubs +
# lib/goal_wire.ml) vs SLA port. P2 face9 volume convergence:
# GwWorld threaded by reference (&GwWorld, in-place mutation)
# instead of by value through ~270 src/harness functions and
# the scen_* chains; Gw*Out carrier structs no longer embed a
# GwWorld copy; print_exec/print_server take &GwWorld; judge/
# continuation/metadata Vec<JsonTField> pushes converged on
# the shared gw_push_field helper. P2 face167 second
# convergence: GwKv storage values lossless packed JsonT
# text, GwPromptInput attachment Vec<JsonT> -> counts,
# gw_push_field/gw_push_kv + harness push_* &Vec in-place;
# dump-sa 364713 -> 313832 (-13.9%), oracle 372 sha
# eb0c5dd5 double-run, JS 372/372 0 diff byte-identical.
# dump-sa 1401479 -> 467739
# lines (52791794 -> 17136671 B, -66.6%/-67.5%), fn-size
# over5000 0 -> 0 peak 4975 (fe_requested_schema, imported),
# no raise. Oracle 372 lines byte-identical x2 (normalized
# msg_*/ses_*/timestamps/directory as before) sha eb0c5dd5,
# JS node --jitless 372/372 0 diff at --fn-size-error 5000,
# byte-identical to pre-change JS.
# WIP: native build-asm not run locally (bear SA rerun by
# xiaomao); this script must not be read as native PASS.
# ORACLE_ONLY=1 stops after oracle; SKIP_NATIVE=1 stops after
# oracle + dump-sa + JS.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/goal_wire"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face9-goal_wire}"
if [ -z "${HOME_TC:-}" ]; then
  for cand in "$HOME/workspace/toolchain-ocaml-4.14.1/root/usr" \
              "$HOME/workspace/toolchain/root/usr"; do
    if [ -x "$cand/bin/ocamlc.opt" ]; then HOME_TC="$cand"; break; fi
  done
  HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
fi
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
probe_tool() {
  for root in "$HOME/workspace/ocaml-sci-merge" \
              "$HOME/workspace/ocaml-sci-js" \
              "$REPO_ROOT/../ocaml-sci-merge" \
              "$HOME/workspace/ocaml-sci" \
              "$REPO_ROOT/../ocaml-sci"; do
    if [ -x "$root/_build/default/$1" ]; then
      echo "$root/_build/default/$1"; return
    fi
  done
  echo "$2"
}
TEST_SLA="${TEST_SLA:-$(probe_tool test/test_sla.exe \
  "$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe")}"
SA="${SA:-$(probe_tool bin/main.exe \
  "$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe")}"
if [ -z "${OCAMLLIB:-}" ]; then
  ocaml_lib="$(dirname "$(dirname "$OCAMLC")")/lib/ocaml"
  if [ -d "$ocaml_lib" ]; then OCAMLLIB="$ocaml_lib";
  else OCAMLLIB="$HOME_TC/lib/ocaml"; fi
fi
export OCAMLLIB
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci}"
missing=0
for tool in "OCAMLC:$OCAMLC" "OCAMLRUN:$OCAMLRUN" "TEST_SLA:$TEST_SLA"; do
  if [ ! -x "${tool#*:}" ]; then
    echo "MISSING TOOL ${tool%%:*}: ${tool#*:} (set ${tool%%:*} or HOME_TC)"
    missing=1
  fi
done
[ "$missing" -eq 0 ] || exit 1
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s); step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
normalize() {
  sed -i -E "s/msg_[A-Za-z0-9]+/msg_#/g; s/ses_[A-Za-z0-9]+/ses_#/g; s/\"created\":-?[0-9]+/\"created\":T/g; s/\"updated\":-?[0-9]+/\"updated\":T/g; s/\"busy\":-?[0-9]+/\"busy\":T/g; s/\"idle\":-?[0-9]+/\"idle\":T/g; s/\"viewed\":-?[0-9]+/\"viewed\":T/g; s/\"archived\":-?[0-9]+/\"archived\":T/g" "$1"
}
step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/message.ml" "$REPO_ROOT/lib/goal.ml" \
   "$REPO_ROOT/lib/session.ml" "$CRATE/tests/stubs/session_runner.ml" \
   "$CRATE/tests/stubs/tui_slash.ml" "$REPO_ROOT/lib/goal_wire.ml" "$WORK/"
cp "$CRATE/tests/goal_wire_oracle.ml" "$WORK/oracle.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/message.ml" "$WORK/goal.ml" "$WORK/session.ml" \
  "$WORK/session_runner.ml" "$WORK/tui_slash.ml" "$WORK/goal_wire.ml" \
  "$WORK/oracle.ml" > "$EVIDENCE/goal_wire_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/goal_wire_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/goal_wire_ocaml.txt" \
  2> "$EVIDENCE/goal_wire_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/goal_wire_oracle_err.log"; exit 1; }
normalize "$EVIDENCE/goal_wire_ocaml.txt"
sed -i "s|\"directory\":\"$REPO_ROOT\"|\"directory\":\"/host/cwd\"|g" \
  "$EVIDENCE/goal_wire_ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/goal_wire_ocaml.txt")"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"; exit 0
fi
step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/goal_wire_harness.sla" \
  > "$EVIDENCE/goal_wire_unit.sa" 2> "$EVIDENCE/goal_wire_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/goal_wire_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/goal_wire_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/goal_wire_unit.sa" \
  -o "$EVIDENCE/goal_wire_harness.mjs") \
  2> "$EVIDENCE/goal_wire_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/goal_wire_buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=4096 \
  "$EVIDENCE/goal_wire_harness.mjs" \
  > "$EVIDENCE/goal_wire_js.txt" 2> "$EVIDENCE/goal_wire_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/goal_wire_js.err"; exit 1; }
normalize "$EVIDENCE/goal_wire_js.txt"
if diff -u "$EVIDENCE/goal_wire_ocaml.txt" "$EVIDENCE/goal_wire_js.txt" \
     > "$EVIDENCE/goal_wire_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/goal_wire_js.txt") lines, 0 diff"
else
  echo "FAIL goal_wire JS differential"
  head -60 "$EVIDENCE/goal_wire_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
echo "native leg: bear SA rerun by xiaomao (not run locally, WIP not PASS)"
