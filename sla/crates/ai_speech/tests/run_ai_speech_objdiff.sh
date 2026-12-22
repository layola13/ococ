#!/usr/bin/env bash
# ai_speech object-mode differential: OCaml oracle
# P2 face220 volume convergence round2: local slim
# AspValue/AspField + local JSONC parser replicate
# jsonm_parse semantics (BOM/comments/trailing
# commas/dup-key first-position last-value/depth
# 512/escapes+surrogates/raw number text; error
# text unobservable), json @import deleted (no
# external SLA consumers, scheme A xiaomao DM
# 82739, recon relay 82750, probe relay 82758);
# widened asp_records_of_chunks to &Vec<Str>,
# alignment collect helpers &items, harness pr
# &Vec<Str> single holders; dump-sa 147522 ->
# 42167 lines (5225361 -> 1454997 B, -71.4%),
# probe 42783 (-71.0%), AGGCPY lines 16221 ->
# 4105, over5000 0 -> 0 peak clone 3427 (import)
# -> asp_clone_value 2865 no raise, oracle 488
# sha 90f9e0c5 double-run identical, JS jitless
# 488/488 0 diff byte-identical to before, runner
# gained oracle double-run + JS leg; GAPS
# P2-ai_speech-2; native pending xiaomao bear SA
# rerun after face219, WIP not PASS.
# (lib/ai_speech.ml) vs SLA port compiled natively
# (dump-sa -> bear build-asm --object + generated runtime
# -> ld -> native run). Seconds-level route per user rule
# 2026-12-20: every step capped at 120s; a step with no
# progress in 120s is killed and diagnosed, never left to
# burn. Exit 0 iff the canonical outputs are identical.
#
# Oracle caliber: lib/ai_speech.ml is pure (no
# environment, files or clock); every input is an
# argument. Floats print as %016Lx bit patterns on the
# oracle side and as u64 bits in 16-digit hex on the SLA
# side, so parse_usage_header and the ElevenLabs
# timestamps compare exact float_of_string_opt /
# Json.as_float results (the port's asp_fos is a
# correctly-rounded conversion; see GAPS.md batch Q).
# JSON inputs are frame/body/line texts parsed with
# Json.parse on the oracle side and jsonm_parse on the
# SLA side; both parsers accept JSONC comments and
# trailing commas, strip a leading BOM and dedup object
# keys first-position/last-value, and the duplicate-key
# probes (co15/co16/cc08/r24) exercise that past the
# parsers. String results print via Printf %S on the
# oracle side and h_quote on the SLA side; long payloads
# (frame bodies, audio_base64) print as length + FNV-1a
# hash + quoted 24-byte head on both sides.
# check_unsupported_full's ?speed/?language take the
# request's own option values; the oracle passes
# ~speed:(Some 1.0) / ~speed:None / omitted forms (the
# float/string instantiation the lib caller uses) while
# the harness passes the request options directly
# (u68/u69 pin omitted == None; see GAPS.md G107).
# Dependency closure: lib/json.ml verbatim (Json.t,
# parse, find, as_float). No other module surface is
# touched by the original, so no stubs are needed.
#
# Env: OCAMLC, TEST_SLA, SA, EVIDENCE.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/ai_speech"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-q-evidence/ai_speech}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/goals/goal/hidden_files/bear-bin-6cc121b/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
mkdir -p "$EVIDENCE"
# WORK lives under EVIDENCE, not /tmp: this environment
# reaps /tmp/tmp.* directories within seconds (observed
# 2026-12-20: mktemp dirs vanish mid-run, breaking
# build-asm/ld outputs).
WORK="$EVIDENCE/work"
rm -rf "$WORK"
mkdir -p "$WORK"
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/ai_speech.ml" "$WORK/"
cp "$CRATE/tests/ai_speech_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/ai_speech.ml" "$WORK/ai_speech_oracle.ml" \
  > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle.txt" 2> "$EVIDENCE/oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -20 "$EVIDENCE/oracle_err.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle2.txt" 2> "$EVIDENCE/oracle2_err.log" \
  || { echo "ORACLE RUN2 FAILED"; tail -20 "$EVIDENCE/oracle2_err.log"; exit 1; }
cmp "$EVIDENCE/oracle.txt" "$EVIDENCE/oracle2.txt" \
  || { echo "ORACLE DOUBLE-RUN MISMATCH"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/oracle.txt")"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/ai_speech_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP FAILED"; tail -20 "$EVIDENCE/dump.err"; exit 1; }
# JS leg: build-js + node jitless vs oracle.
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/ai_speech_harness.mjs") 2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/ai_speech_harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/js.err"; exit 1; }
if diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
  echo "ai_speech JS differential: $(wc -l < "$EVIDENCE/js.txt") lines, 0 diff"
else
  echo "ai_speech JS differential: FAIL"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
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
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -20 "$EVIDENCE/runtime.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/build.err" \
  || { echo "BUILD FAILED"; tail -20 "$EVIDENCE/build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/sla.txt" 2> "$EVIDENCE/run.err") \
  || { echo "RUN FAILED"; tail -20 "$EVIDENCE/run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/sla.txt")"

if diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/sla.txt" > "$EVIDENCE/diff.txt"; then
  echo "PASS ai_speech object-mode differential: $(wc -l < "$EVIDENCE/oracle.txt") lines, 0 diff" | tee "$EVIDENCE/verdict.txt"
else
  echo "FAIL ai_speech object-mode differential" | tee "$EVIDENCE/verdict.txt"
  head -60 "$EVIDENCE/diff.txt"
  exit 1
fi
step "done"
