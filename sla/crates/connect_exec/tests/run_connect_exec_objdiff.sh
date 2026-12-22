#!/usr/bin/env bash
# connect_exec object-mode differential. The oracle
# P2 face182 second volume convergence: CeIntegration
# methods/connections and CeAccountsView.accounts ->
# packed codec text, action/toast/push carriers by &
# (ce_action_clone deleted); dump-sa 258456 -> 201454
# lines (9156573 -> 7138461 B, -22.1%/-22.0%),
# fn-size over5000 0 -> 0 peak jval_clone 3427
# (import). Oracle 73 lines sha 78618ec4 double-run
# byte-identical; JS 73/73 0 diff byte-identical to
# before. Native pending (WIP, not PASS).
# drives the real lib/connect_exec.ml + lib/json.ml
# with auth_models/auth_login/connect/tui_screens/
# tui_app stubs. P2 face22 volume convergence: see
# GAPS P2-connect_exec-1.
# WIP: native build-asm not run locally (bear SA rerun
# by xiaomao); not native PASS. ORACLE_ONLY=1 stops
# after oracle; SKIP_NATIVE=1 stops after oracle +
# dump-sa + JS.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/connect_exec"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face22-connect_exec}"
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
step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/connect_exec.ml" "$WORK/"
cp "$CRATE/tests/auth_models_stub.ml" "$WORK/auth_models.ml"
cp "$CRATE/tests/auth_login_stub.ml" "$WORK/auth_login.ml"
cp "$CRATE/tests/connect_stub.ml" "$WORK/connect.ml"
cp "$CRATE/tests/tui_screens_stub.ml" "$WORK/tui_screens.ml"
cp "$CRATE/tests/tui_app_stub.ml" "$WORK/tui_app.ml"
cp "$CRATE/tests/oracle_connect_exec.ml" "$WORK/oracle.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/auth_models.ml" "$WORK/auth_login.ml" \
  "$WORK/connect.ml" "$WORK/tui_screens.ml" "$WORK/tui_app.ml" \
  "$WORK/connect_exec.ml" "$WORK/oracle.ml" > "$EVIDENCE/connect_exec_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/connect_exec_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/connect_exec_ocaml.txt" \
  2> "$EVIDENCE/connect_exec_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/connect_exec_oracle_err.log"; exit 1; }
sed -i "s|\"directory\":\"$REPO_ROOT\"|\"directory\":\"/host/cwd\"|g" \
  "$EVIDENCE/connect_exec_ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/connect_exec_ocaml.txt")"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"; exit 0
fi
step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/connect_exec_harness.sla" \
  > "$EVIDENCE/connect_exec_unit.sa" 2> "$EVIDENCE/connect_exec_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/connect_exec_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/connect_exec_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/connect_exec_unit.sa" \
  -o "$EVIDENCE/connect_exec_harness.mjs") \
  2> "$EVIDENCE/connect_exec_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/connect_exec_buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=4096 \
  "$EVIDENCE/connect_exec_harness.mjs" \
  > "$EVIDENCE/connect_exec_js.txt" 2> "$EVIDENCE/connect_exec_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/connect_exec_js.err"; exit 1; }
if diff -u "$EVIDENCE/connect_exec_ocaml.txt" "$EVIDENCE/connect_exec_js.txt" \
     > "$EVIDENCE/connect_exec_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/connect_exec_js.txt") lines, 0 diff"
else
  echo "FAIL connect_exec JS differential"
  head -60 "$EVIDENCE/connect_exec_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
echo "native leg: bear SA rerun by xiaomao (not run locally, WIP not PASS)"
