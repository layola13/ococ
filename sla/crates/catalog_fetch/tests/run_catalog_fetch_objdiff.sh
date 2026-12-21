#!/usr/bin/env bash
# catalog_fetch object-mode differential. The oracle drives the
# real lib/catalog_fetch.ml; unported dependencies are stubbed
# with verbatim closure extractions / host injection mirrored by
# the SLA CfHost (see catalog_fetch_oracle.ml header):
# Models_catalog (free_models closure + catalog_of_json_text
# verbatim), Service.sha1_hex, Http_engine scripted queue,
# Global_paths bin, Catalog_snapshot small snapshot. Free_models,
# Json, Variant, Provider_packages, Aisdk_native, Provider_env,
# Model_ref and Which_util are the real modules. The KV/decoded
# cache run against a real temp tree; gzip is a fake script
# implementing the "GZ1:" transform. Floats compare by exact
# bits via JSON text; dated cases agree for any today in
# 2020..2998 (SLA today = "2026-12-20").
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/catalog_fetch"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-ad6/catalog_fetch}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/model_ref.ml" \
   "$REPO_ROOT/lib/provider_env.ml" "$REPO_ROOT/lib/provider_packages.ml" \
   "$REPO_ROOT/lib/aisdk_native.ml" "$REPO_ROOT/lib/variant.ml" \
   "$REPO_ROOT/lib/free_models.ml" "$REPO_ROOT/lib/which_util.ml" \
   "$REPO_ROOT/lib/catalog_fetch.ml" "$WORK/"
cp "$CRATE/tests/service_stub.ml" "$WORK/service.ml"
cp "$CRATE/tests/models_catalog_stub.ml" "$WORK/models_catalog.ml"
cp "$CRATE/tests/http_engine_stub.ml" "$WORK/http_engine.ml"
cp "$CRATE/tests/global_paths_stub.ml" "$WORK/global_paths.ml"
cp "$CRATE/tests/catalog_snapshot_stub.ml" "$WORK/catalog_snapshot.ml"
cp "$CRATE/tests/catalog_fetch_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/model_ref.ml" "$WORK/provider_env.ml" \
  "$WORK/provider_packages.ml" "$WORK/aisdk_native.ml" "$WORK/variant.ml" \
  "$WORK/service.ml" "$WORK/models_catalog.ml" "$WORK/free_models.ml" \
  "$WORK/which_util.ml" "$WORK/global_paths.ml" "$WORK/http_engine.ml" \
  "$WORK/catalog_snapshot.ml" "$WORK/catalog_fetch.ml" \
  "$WORK/catalog_fetch_oracle.ml" > "$EVIDENCE/catalog_fetch_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/catalog_fetch_oracle_build.log"; exit 1; }
for i in 1 2; do
  mkdir -p "$WORK/run$i"
  (cd "$WORK/run$i" && timeout 120 "$OCAMLRUN" "$WORK/oracle") > "$EVIDENCE/catalog_fetch_ocaml$i.txt" 2> "$EVIDENCE/catalog_fetch_oracle_err$i.log" \
    || { echo "ORACLE RUN $i FAILED"; tail -5 "$EVIDENCE/catalog_fetch_oracle_err$i.log"; exit 1; }
done
cp "$EVIDENCE/catalog_fetch_ocaml1.txt" "$EVIDENCE/catalog_fetch_ocaml.txt"
if ! diff -q "$EVIDENCE/catalog_fetch_ocaml1.txt" "$EVIDENCE/catalog_fetch_ocaml2.txt" > /dev/null; then
  echo "FAIL oracle not byte-identical across two runs"
  diff -u "$EVIDENCE/catalog_fetch_ocaml1.txt" "$EVIDENCE/catalog_fetch_ocaml2.txt" | head -60
  exit 1
fi
step "oracle lines: $(wc -l < "$EVIDENCE/catalog_fetch_ocaml.txt") (byte-identical x2)"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"
  exit 0
fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/catalog_fetch_harness.sla" > "$EVIDENCE/catalog_fetch_unit.sa" 2> "$EVIDENCE/catalog_fetch_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/catalog_fetch_dump.err"; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/catalog_fetch_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error ${FN_SIZE:-5000} \
  build-js "$EVIDENCE/catalog_fetch_unit.sa" \
  -o "$EVIDENCE/catalog_fetch_harness.mjs") \
  2> "$EVIDENCE/catalog_fetch_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/catalog_fetch_buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/catalog_fetch_harness.mjs" \
  > "$EVIDENCE/catalog_fetch_js.txt" \
  2> "$EVIDENCE/catalog_fetch_js.err"
js_rc=$?
if [ "$js_rc" -ne 0 ]; then
  echo "WARNING node rc=$js_rc after printing $(wc -l < "$EVIDENCE/catalog_fetch_js.txt") lines"
fi
if diff -u "$EVIDENCE/catalog_fetch_ocaml.txt" \
     "$EVIDENCE/catalog_fetch_js.txt" \
     > "$EVIDENCE/catalog_fetch_js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/catalog_fetch_js.txt") lines, 0 diff"
else
  echo "FAIL catalog_fetch JS differential"
  head -60 "$EVIDENCE/catalog_fetch_js_diff.txt"
  exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
cp "$EVIDENCE/catalog_fetch_unit.sa" "$WORK/unit.sa"
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
externs, seen = [], set()
for line in src.splitlines():
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen: seen.add(name); externs.append(line)
m = re.search(r"@main\(\)\s*->\s*(\w+)", src)
sig = m.group(1) if m else "void"
out = ["// generated: runtime externs + main real signature (73097)",
       f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" --fn-size-error ${FN_SIZE:-5000} build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout "${BUILD_TIMEOUT:-120}" "$SA" --fn-size-error ${FN_SIZE:-5000} build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/catalog_fetch_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/catalog_fetch_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout "${RUN_TIMEOUT:-120}" "$WORK/unit.bin" > "$EVIDENCE/catalog_fetch_sla.txt" 2> "$EVIDENCE/catalog_fetch_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/catalog_fetch_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/catalog_fetch_sla.txt")"

if diff -u "$EVIDENCE/catalog_fetch_ocaml.txt" "$EVIDENCE/catalog_fetch_sla.txt" > "$EVIDENCE/catalog_fetch_diff.txt"; then
  echo "PASS catalog_fetch object-mode differential: $(wc -l < "$EVIDENCE/catalog_fetch_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/catalog_fetch_verdict.txt"
else
  echo "FAIL catalog_fetch object-mode differential" | tee "$EVIDENCE/catalog_fetch_verdict.txt"
  head -60 "$EVIDENCE/catalog_fetch_diff.txt"
  exit 1
fi
step "done"
