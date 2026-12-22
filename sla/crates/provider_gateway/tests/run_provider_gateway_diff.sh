#!/usr/bin/env bash
# Differential run: OCaml original (lib/provider_gateway.ml over
# P2 face228 volume convergence round2: local slim
# PgValue/PgField replace JsonE/JsonEPair, json
# @import deleted (no external SLA consumers;
# provider_gateway_gateway_url parameter type changes
# Option<JsonE> -> &Option<PgValue>, scheme A
# baseline relay 83025, probe relay 83031);
# widened gateway_url/url_line to &Option<PgValue>
# with harness holders; dump-sa 132195 -> 6193
# lines (4674300 -> 206640 B, -95.3%), probe 7405
# (-94.4%), AGGCPY lines 15055 -> 293, over5000
# 0 -> 0 peak jval_clone 3427 (import) -> urls_b
# 836 no raise, oracle 36 sha 5bdcdc1b double-run
# identical, JS jitless 36/36 0 diff byte-identical
# to before, runner gained oracle double-run + JS
# leg; GAPS P2-provider_gateway-2; native pending
# xiaomao bear SA rerun after face227, WIP not PASS.
# lib/json.ml + verbatim dependency faces) vs SLA port.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/json.ml lib/provider_gateway.ml "$WORK/"
cp sla/crates/provider_gateway/tests/provider_plugins_face.ml "$WORK/provider_plugins.ml"
cp sla/crates/provider_gateway/tests/provider_bedrock_face.ml "$WORK/provider_bedrock.ml"
cp sla/crates/provider_gateway/tests/shared_cache_face.ml "$WORK/shared_cache.ml"
cp sla/crates/provider_gateway/tests/provider_gateway_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/provider_bedrock.ml" "$WORK/shared_cache.ml" \
  "$WORK/provider_plugins.ml" "$WORK/provider_gateway.ml" \
  "$WORK/provider_gateway_oracle.ml"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/provider_gateway_ocaml.txt"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/provider_gateway_ocaml2.txt"
cmp "$EVIDENCE/provider_gateway_ocaml.txt" "$EVIDENCE/provider_gateway_ocaml2.txt" \
  || { echo "ORACLE DOUBLE-RUN MISMATCH"; exit 1; }

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
# dump-sa + JS leg: build-js + node jitless vs oracle.
SA_STD_PATH="${SA_STD_PATH_DUMP:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}" \
  timeout 300 "$SLA_TEST_SLA" --dump-sa sla/crates/provider_gateway/tests/provider_gateway_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP-SA FAILED"; tail -5 "$EVIDENCE/dump.err"; exit 1; }
echo "dump-sa lines: $(wc -l < "$WORK/unit.sa")"
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/provider_gateway_harness.mjs") 2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/provider_gateway_harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/js.err"; exit 1; }
if diff -u "$EVIDENCE/provider_gateway_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
  echo "provider_gateway JS differential: $(wc -l < "$EVIDENCE/js.txt") lines, 0 diff"
else
  echo "provider_gateway JS differential: FAIL"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/provider_gateway/tests/provider_gateway_harness.sla > "$EVIDENCE/provider_gateway_sla_raw.txt" 2> "$EVIDENCE/provider_gateway_sla_stderr.txt"
python3 - "$EVIDENCE/provider_gateway_sla_raw.txt" "$EVIDENCE/provider_gateway_sla.txt" <<'PY'
import sys
raw = open(sys.argv[1], "rb").read().decode("utf-8", "surrogateescape")
marker = "stdout: "
pos = raw.find(marker)
if pos < 0:
    sys.exit("no stdout marker in runner output")
body = raw[pos + len(marker):]
if body.endswith("\n"):
    body = body[:-1]
out = []
i = 0
while i < len(body):
    c = body[i]
    if c == "\\" and i + 1 < len(body):
        n = body[i + 1]
        if n == "n":
            out.append("\n"); i += 2; continue
        if n == "t":
            out.append("\t"); i += 2; continue
        if n == "\\":
            out.append("\\"); i += 2; continue
        if n == '"':
            out.append('"'); i += 2; continue
        if n == "r":
            out.append("\r"); i += 2; continue
    out.append(c); i += 1
open(sys.argv[2], "w", encoding="utf-8", newline="").write("".join(out))
PY

if diff -u "$EVIDENCE/provider_gateway_ocaml.txt" "$EVIDENCE/provider_gateway_sla.txt" > "$EVIDENCE/provider_gateway_diff.txt"; then
  echo "provider_gateway differential: PASS ($(wc -l < "$EVIDENCE/provider_gateway_ocaml.txt") canonical lines, 0 diff)"
else
  echo "provider_gateway differential: FAIL"
  cat "$EVIDENCE/provider_gateway_diff.txt"
  exit 1
fi
