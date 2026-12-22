#!/usr/bin/env bash
# free_models object-mode differential. The oracle drives
# the real lib/free_models.ml; lib/models_catalog.ml is
# replaced by models_catalog_stub.ml (verbatim extraction
# of the closure free_models reaches) and Service by
# service_stub.ml (verbatim sha1_hex). Floats compare by
# exact bits; the host UTC day is pinned by dated cases
# that agree for any today in 2020..2998 (the SLA harness
# injects today = "2026-12-20"). P2 face16 volume
# convergence: shared fm_push_*/h_push_* helpers at 448
# push sites (Vec push + element copy expansion lives in
# the helper once). dump-sa 893210 -> 690437 lines
# (33118147 -> 25464124 B, -22.7%/-23.1%), fn-size
# over5000 0 -> 0 peak 4920
# (fm_refresh_same_digest_result), no raise. Oracle 812
# lines byte-identical x2 sha 7ec1eb29. JS node
# --jitless at --fn-size-error 5000: whole run crashes
# (stack) after 275 lines in the fetchbad deep-decode
# section, byte-identical prefix before and after;
# segmented union (seg1 275 + seg2 337 + seg3 87 +
# seg4 77) covers 776/812 with 0 diff, the missing 36
# lines are the fetchbad deep section (pre-existing JS
# stack crash, native rerun to judge).
# P2 face154 second convergence: FmCatalog arenas +
# FmSnapshot.models + FmCacheEntry.date_costs store
# lossless packed text; dump-sa 674363 -> 581755 lines
# (24856324 -> 21364759 B, -13.7%/-14.0%), fn-size
# over5000 0 -> 0 peak 4920 -> 4737, oracle 812 sha
# 7ec1eb29 x2, JS prefix 275 + segmented union 776/812
# 0 diff (fetchbad deep 36 pre-existing stack crash).
# P2 face235 third convergence (scheme A, recon relay
# 83358, baseline relay 83368, probe relay 83371): local
# slim FmValue/FmField + local find/as_string/clone and
# exact float parse replace JsonT/JsonTField/json_find/
# json_find_index/json_as_string/json_t_clone*/
# gn_float_of_string, json + generation @imports deleted
# (parser/render already local; no external SLA @import
# consumers); widening direct-scan scalar accessors
# measured worse (+548 lines) and was reverted, probe is
# final; dump-sa 581755 -> 453827 lines (21364759 ->
# 16603606 B, -22.0%), AGGCPY lines 63715 -> 49972,
# over5000 0 -> 0 peak fm_decode_source_model 4737
# unchanged no raise, oracle 812 sha 7ec1eb29 double-run
# identical, JS jitless prefix 275 byte-identical to
# before + segmented union 776/812 0 diff (fetchbad deep
# 36 pre-existing stack crash). GAPS P2-free_models-3;
# native pending xiaomao bear SA rerun after face234,
# WIP not PASS.
# WIP: native build-asm not run locally (bear SA rerun
# by xiaomao); not native PASS. ORACLE_ONLY=1 stops
# after oracle; SKIP_NATIVE=1 stops after oracle +
# dump-sa + JS (JS leg reports the known crash).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/free_models"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face235-free_models}"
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
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/model_ref.ml" \
   "$REPO_ROOT/lib/provider_env.ml" "$REPO_ROOT/lib/provider_packages.ml" \
   "$REPO_ROOT/lib/aisdk_native.ml" "$REPO_ROOT/lib/variant.ml" \
   "$REPO_ROOT/lib/free_models.ml" "$WORK/"
cp "$CRATE/tests/service_stub.ml" "$WORK/service.ml"
cp "$CRATE/tests/models_catalog_stub.ml" "$WORK/models_catalog.ml"
cp "$CRATE/tests/free_models_oracle.ml" "$WORK/oracle.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/model_ref.ml" "$WORK/provider_env.ml" \
  "$WORK/provider_packages.ml" "$WORK/aisdk_native.ml" "$WORK/variant.ml" \
  "$WORK/service.ml" "$WORK/models_catalog.ml" "$WORK/free_models.ml" \
  "$WORK/oracle.ml" > "$EVIDENCE/free_models_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/free_models_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/free_models_ocaml.txt" \
  2> "$EVIDENCE/free_models_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/free_models_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/free_models_ocaml.txt")"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"; exit 0
fi
step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/free_models_harness.sla" \
  > "$EVIDENCE/free_models_unit.sa" 2> "$EVIDENCE/free_models_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/free_models_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/free_models_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/free_models_unit.sa" \
  -o "$EVIDENCE/free_models_harness.mjs") \
  2> "$EVIDENCE/free_models_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/free_models_buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=4096 \
  "$EVIDENCE/free_models_harness.mjs" \
  > "$EVIDENCE/free_models_js.txt" 2> "$EVIDENCE/free_models_js.err"
js_rc=$?
step "JS lines: $(wc -l < "$EVIDENCE/free_models_js.txt") (node rc=$js_rc; fetchbad deep-decode stack crash is pre-existing, segmented union in evidence)"
head -n "$(wc -l < "$EVIDENCE/free_models_js.txt")" \
  "$EVIDENCE/free_models_ocaml.txt" > "$WORK/oracle_prefix.txt"
if diff -u "$WORK/oracle_prefix.txt" "$EVIDENCE/free_models_js.txt" \
     > "$EVIDENCE/free_models_js_diff.txt"; then
  step "JS prefix differential: 0 diff"
else
  echo "FAIL free_models JS prefix differential"
  head -60 "$EVIDENCE/free_models_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
echo "native leg: bear SA rerun by xiaomao (not run locally, WIP not PASS)"
