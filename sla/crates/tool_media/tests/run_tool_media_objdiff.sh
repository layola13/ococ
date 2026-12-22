#!/usr/bin/env bash
# tool_media object-mode differential: oracle (real lib/tool_media.ml
# P2 face213 volume convergence round2 (scheme A, xiaomao
# DM 82502): local slim TmValue{TNull,TBool,TNum,TStr,TArr,
# TObj(Vec<TmField>)} replaces JsonT; json/config_model/
# generation @imports deleted (str_util only; no external
# SLA consumers; public-surface change tm_setting_of_json
# JsonT -> &TmValue approved). Config_model.decode
# localized (tm_decode_selection: short via tm_parse_ref,
# object providerID/model/variant first-match + id checks);
# exact float_of_string chain copied from generation
# renamed tm_ (incl. f64 bits helpers) so duration as_int
# rounding edge is preserved; harness local JSON parser
# (text cases verbatim, duplicate-key order, raw number
# spelling). Widened resolve/duration/setting/push-chain/
# finished-output value threading -> &. dump-sa 166304 ->
# 24081 lines (5913678 -> 824130 B, -85.5%), probe 27806
# (-83.3%), AGGCPY lines 16546 -> 1236, fn-size over5000
# 0 -> 0 peak jval_clone 3427 (import) -> h_parse_value
# 2471 no raise. Oracle 557 lines sha ca215253 double-run
# identical; JS node --jitless --stack-size=8000
# @fn-size-error 5000 557/557 0 diff byte-identical to
# oracle and before. Runner gained oracle double-run +
# JS leg; native pending bear SA rerun (WIP, not PASS).
# compiles the real lib/tool_media.ml + lib/json.ml
# with stub Credential/Connect/Provider_bedrock modules
# carrying only the used surface verbatim (credential value
# types, console_server, sha256) because the real modules
# pull in the whole CLI dependency chain. The console
# transport is a scripted response queue on both sides;
# every request (method/path/body) is logged and compared.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tool_media"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-u-evidence}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/goals/goal/hidden_files/bear-bin-6cc121b/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d "$EVIDENCE/work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/model_ref.ml" "$REPO_ROOT/lib/config_model.ml" "$REPO_ROOT/lib/tool_media.ml" "$WORK/"
cp "$CRATE/tests/tool_media_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/model_ref.ml" "$WORK/config_model.ml" \
  "$WORK/tool_media.ml" "$WORK/tool_media_oracle.ml" > "$EVIDENCE/tool_media_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/tool_media_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/tool_media_ocaml.txt" 2> "$EVIDENCE/tool_media_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/tool_media_oracle_err.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/tool_media_ocaml2.txt" 2>> "$EVIDENCE/tool_media_oracle_err.log" \
  || { echo "ORACLE RUN2 FAILED"; exit 1; }
cmp "$EVIDENCE/tool_media_ocaml.txt" "$EVIDENCE/tool_media_ocaml2.txt" \
  || { echo "ORACLE DOUBLE-RUN DIFF"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/tool_media_ocaml.txt")"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/tool_media_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/tool_media_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/tool_media_dump.err"; exit 1; }
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
step "JS leg"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/tool_media_harness.mjs") 2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/tool_media_harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/js.err"; exit 1; }
if diff -u "$EVIDENCE/tool_media_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
  echo "JS differential: $(wc -l < "$EVIDENCE/js.txt") lines, 0 diff"
else
  echo "FAIL tool_media JS differential"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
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
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/tool_media_build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/tool_media_build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/tool_media_sla.txt" 2> "$EVIDENCE/tool_media_run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/tool_media_run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/tool_media_sla.txt")"

if diff -u "$EVIDENCE/tool_media_ocaml.txt" "$EVIDENCE/tool_media_sla.txt" > "$EVIDENCE/tool_media_diff.txt"; then
  echo "PASS tool_media object-mode differential: $(wc -l < "$EVIDENCE/tool_media_ocaml.txt") lines, 0 diff" | tee "$EVIDENCE/tool_media_verdict.txt"
else
  echo "FAIL tool_media object-mode differential" | tee "$EVIDENCE/tool_media_verdict.txt"
  head -60 "$EVIDENCE/tool_media_diff.txt"
  exit 1
fi
step "done"
