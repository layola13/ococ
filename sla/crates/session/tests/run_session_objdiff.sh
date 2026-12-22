#!/usr/bin/env bash
# session object-mode differential: oracle (lib/json.ml +
# lib/message.ml + lib/session.ml) vs SLA port. P2 face15
# volume convergence (largest unconverged crate in the
# face15 re-ranking at 8ef4fcc, 913327 dump-sa lines;
# acp skipped as Kit's, models_catalog/catalog_fetch
# already converged): SeSession threaded by reference
# (&SeSession, in-place mutation) through the src
# transition functions and the harness scen_* chains
# (single st holder) instead of by value; se_create
# becomes se_create_into(host, &params, &out) with
# params_* filling a caller-owned SeCreateParams via
# default_params_into; se_push_field/push_field/push_json
# take &Vec and push in place. dump-sa 913327 -> 305048
# lines (33999103 -> 10999433 B, -66.6%/-67.6%; push
# step 895450, session step 798738), fn-size over5000
# 0 -> 0 peak 4975 (fe_requested_schema, imported), no
# raise. Oracle 133 lines byte-identical x2 after the
# standing normalization (msg_*/ses_*/timestamps/
# directory) sha b59a88e3, JS node --jitless 133/133
# 0 diff at --fn-size-error 5000, byte-identical to
# pre-change JS.
# P2 face170 second convergence (stacked cf54a05):
# SeSession/SeCreateParams metadata + permissions and
# SeRevert.files become lossless packed JsonT text
# (se_pack_json codec, duplicate keys/raw number text
# preserved, blank = absent, has_* retained); packed
# direct readers (se_field_span/se_string_field/
# se_filtered_metadata span rebuild, se_cwd/se_set_cwd
# packed), Session.Info builders return packed text
# (se_entry/se_pack_object entry tables, metadata/
# permissions/files inserted packed, se_packed_to_json
# writer), clone_fields/clone_jsons/se_push_field
# deleted, se_push_message/se_assign_message shared
# wide-message copy. Probe1 packed-only 262453 (-0.9%,
# unpack codec ate the cut), probe2 packed readers +
# info packed 239231 (-9.7%), final 237633 lines /
# 8489512 B (-10.3%/-10.7% vs 264935/9501153), own
# 52404 -> 25102, over5000 0, peak fe_requested_schema
# 4975 (import) unchanged, no raise, AGGCPY 27303 ->
# 23801. Oracle 133 sha b59a88e3 double-run, JS jitless
# 133/133 0 diff byte-identical to before. GAPS
# P2-session-2. WIP, not PASS.
# WIP: native build-asm not run locally (bear SA rerun by
# xiaomao); this script must not be read as native PASS.
# ORACLE_ONLY=1 stops after oracle; SKIP_NATIVE=1 stops
# after oracle + dump-sa + JS.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/session"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face15-session}"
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
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/message.ml" \
   "$REPO_ROOT/lib/session.ml" "$WORK/"
cp "$CRATE/tests/session_oracle.ml" "$WORK/oracle.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/message.ml" "$WORK/session.ml" \
  "$WORK/oracle.ml" > "$EVIDENCE/session_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/session_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/session_ocaml.txt" \
  2> "$EVIDENCE/session_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/session_oracle_err.log"; exit 1; }
normalize "$EVIDENCE/session_ocaml.txt"
sed -i "s|\"directory\":\"$REPO_ROOT\"|\"directory\":\"/host/cwd\"|g" \
  "$EVIDENCE/session_ocaml.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/session_ocaml.txt")"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"; exit 0
fi
step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/session_harness.sla" \
  > "$EVIDENCE/session_unit.sa" 2> "$EVIDENCE/session_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/session_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/session_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/session_unit.sa" \
  -o "$EVIDENCE/session_harness.mjs") \
  2> "$EVIDENCE/session_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/session_buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=4096 \
  "$EVIDENCE/session_harness.mjs" \
  > "$EVIDENCE/session_js.txt" 2> "$EVIDENCE/session_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/session_js.err"; exit 1; }
normalize "$EVIDENCE/session_js.txt"
if diff -u "$EVIDENCE/session_ocaml.txt" "$EVIDENCE/session_js.txt" \
     > "$EVIDENCE/session_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/session_js.txt") lines, 0 diff"
else
  echo "FAIL session JS differential"
  head -60 "$EVIDENCE/session_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
echo "native leg: bear SA rerun by xiaomao (not run locally, WIP not PASS)"
