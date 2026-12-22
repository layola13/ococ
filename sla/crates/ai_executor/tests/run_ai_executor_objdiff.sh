#!/usr/bin/env bash
# ai_executor object-mode differential. The oracle
# compiles the real lib/ai_executor.ml +
# lib/provider_error.ml + lib/json.ml with
# Provider_transport/Tui_util surfaces extracted
# verbatim (tests/oracle_src/). The wall clock is
# pinned for retry_after_ms cases; handler/middleware/
# driver/connect are scripted identically on both
# sides. P2 face21 volume convergence: see GAPS
# P2-ai_executor-1; face155 second
# convergence &AePool/&AeExecState: P2-ai_executor-2.
# WIP: native build-asm not run locally (bear SA rerun
# by xiaomao); not native PASS. ORACLE_ONLY=1 stops
# after oracle; SKIP_NATIVE=1 stops after oracle +
# dump-sa + JS.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/ai_executor"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face21-ai_executor}"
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
cp "$CRATE/tests/oracle_src/json.ml" "$CRATE/tests/oracle_src/provider_error.ml" \
   "$CRATE/tests/oracle_src/provider_transport.ml" "$CRATE/tests/oracle_src/tui_util.ml" \
   "$CRATE/tests/oracle_src/ai_executor.ml" "$WORK/"
cp "$CRATE/tests/oracle_ai_executor.ml" "$WORK/oracle.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/provider_error.ml" "$WORK/provider_transport.ml" \
  "$WORK/tui_util.ml" "$WORK/ai_executor.ml" "$WORK/oracle.ml" > "$EVIDENCE/ai_executor_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/ai_executor_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/ai_executor_ocaml.txt" \
  2> "$EVIDENCE/ai_executor_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/ai_executor_oracle_err.log"; exit 1; }
sed -i "s|\"directory\":\"$REPO_ROOT\"|\"directory\":\"/host/cwd\"|g" \
  "$EVIDENCE/ai_executor_ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/ai_executor_ocaml.txt")"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"; exit 0
fi
step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/ai_executor_harness.sla" \
  > "$EVIDENCE/ai_executor_unit.sa" 2> "$EVIDENCE/ai_executor_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/ai_executor_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/ai_executor_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/ai_executor_unit.sa" \
  -o "$EVIDENCE/ai_executor_harness.mjs") \
  2> "$EVIDENCE/ai_executor_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/ai_executor_buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=4096 \
  "$EVIDENCE/ai_executor_harness.mjs" \
  > "$EVIDENCE/ai_executor_js.txt" 2> "$EVIDENCE/ai_executor_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/ai_executor_js.err"; exit 1; }
if diff -u "$EVIDENCE/ai_executor_ocaml.txt" "$EVIDENCE/ai_executor_js.txt" \
     > "$EVIDENCE/ai_executor_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/ai_executor_js.txt") lines, 0 diff"
else
  echo "FAIL ai_executor JS differential"
  head -60 "$EVIDENCE/ai_executor_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
echo "native leg: bear SA rerun by xiaomao (not run locally, WIP not PASS)"
