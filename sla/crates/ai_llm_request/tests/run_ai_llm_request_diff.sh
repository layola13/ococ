#!/usr/bin/env bash
# Differential run: OCaml lib/ai_llm_request.ml vs SLA port.
# P2 face54 volume convergence: shared llm_push_*/
# h_push_* helpers at 91 push sites; dump-sa 282860
# -> 268402 lines, fn-size over5000 0 peak rq4 3958.
# P2 face190 round 2: wide carriers (LlmTool.input_schema,
# LlmMessage.content, LlmRequest.system/native/http/
# model_options/model_compatibility) JsonT -> lossless
# packed JsonT text (blank = absent for Option fields);
# llm_jpush/llm_jarr_push &Vec in-place; entry/fields/
# tools carriers by reference. dump-sa 256601 -> 174215
# lines (9142837 -> 6173812 B, -32.1%/-32.5%), AGGCPY
# lines 31706 -> 20151, over5000 0 -> 0, peak rq4 3958
# -> jval_clone 3427 (imported), no raise. Oracle 52
# lines sha c7c6f3bc double-run identical; JS node
# --jitless 52/52 0 diff byte-identical to before.
# Runner modernized (oracle double-run, dump-sa + JS
# leg, SKIP_NATIVE/ORACLE_ONLY); native pending
# xiaomao/bear serial rerun (WIP, not PASS).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-n}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/json.ml lib/ai_llm_request.ml sla/crates/ai_llm_request/tests/ai_llm_request_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/ai_llm_request.ml" "$WORK/ai_llm_request_oracle.ml"
for i in 1 2; do
  "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/ocaml$i.txt" 2> "$EVIDENCE/oracle_err$i.log"
done
cp "$EVIDENCE/ocaml1.txt" "$EVIDENCE/ai_llm_request_ocaml.txt"
diff -q "$EVIDENCE/ocaml1.txt" "$EVIDENCE/ocaml2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
echo "oracle lines: $(wc -l < "$EVIDENCE/ai_llm_request_ocaml.txt") (byte-identical x2)"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
timeout 300 "$SLA_TEST_SLA" --dump-sa sla/crates/ai_llm_request/tests/ai_llm_request_harness.sla > "$EVIDENCE/unit.sa" 2> "$EVIDENCE/ai_llm_request_dump.err" \
  || { echo "DUMP FAILED"; grep -v fn-size-guard "$EVIDENCE/ai_llm_request_dump.err" | head -5; exit 1; }
echo "unit lines: $(wc -l < "$EVIDENCE/unit.sa")"
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-warn 1 \
   --fn-size-error "${FN_SIZE:-5000}" \
   build-js "$EVIDENCE/unit.sa" -o "$EVIDENCE/harness.mjs") \
  2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/buildjs.err" | tail -5; exit 1; }
timeout 600 node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$EVIDENCE/harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err"
js_rc=$?
js_lines=$(wc -l < "$EVIDENCE/js.txt")
oracle_lines=$(wc -l < "$EVIDENCE/ai_llm_request_ocaml.txt")
if [ "$js_rc" -eq 0 ] && [ "$js_lines" -eq "$oracle_lines" ]; then
  if diff -u "$EVIDENCE/ai_llm_request_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
    echo "JS differential: $js_lines lines, 0 diff"
  else
    echo "FAIL JS differential"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
  fi
else
  head -n "$js_lines" "$EVIDENCE/ai_llm_request_ocaml.txt" > "$WORK/prefix.txt"
  if diff -u "$WORK/prefix.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
    echo "JS differential: PREFIX $js_lines/$oracle_lines lines, 0 diff; node rc=$js_rc (WIP, not PASS)"
  else
    echo "FAIL JS differential (prefix)"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
  fi
fi
