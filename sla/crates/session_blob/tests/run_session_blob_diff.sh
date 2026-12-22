#!/usr/bin/env bash
# Differential run: OCaml lib/session_blob.ml vs SLA port.
# P2 face203 volume convergence round2: pending/
# message/carriers by reference in place (probe
# 192081 -> 166624, -13.3%), widened push-helper
# dedup + obj-fields direct match + sha chain &
# threading (pair inline trial worse, reverted);
# dump-sa 192081 -> 160889 lines (6826377 ->
# 5704118 B, -16.2%), AGGCPY lines
# 20692 -> 17730, fn-size over5000 0 -> 0 peak
# jval_clone 3427 (import) no raise. Oracle 38
# lines sha 80b650db double-run identical; JS
# node --jitless --stack-size=8000 @fn-size-error
# 5000 38/38 0 diff byte-identical to oracle and
# before. Runner gained oracle double-run + JS
# leg + SKIP_NATIVE; native pending bear SA
# rerun (WIP, not PASS).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-n}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp sla/crates/session_blob/tests/message_stub.ml "$WORK/message.ml"
cp sla/crates/session_blob/tests/provider_bedrock_face.ml "$WORK/provider_bedrock.ml"
cp sla/crates/session_blob/tests/mime_face.ml "$WORK/mime.ml"
cp sla/crates/session_blob/tests/session_blob_face.ml "$WORK/session_blob.ml"
cp sla/crates/session_blob/tests/session_blob_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/message.ml" "$WORK/provider_bedrock.ml" "$WORK/mime.ml" "$WORK/session_blob.ml" "$WORK/session_blob_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/session_blob_ocaml.txt"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/session_blob_ocaml2.txt"
cmp "$EVIDENCE/session_blob_ocaml.txt" "$EVIDENCE/session_blob_ocaml2.txt" || { echo "ORACLE DOUBLE-RUN DIFF"; exit 1; }
echo "oracle double-run byte-identical: $(wc -l < "$EVIDENCE/session_blob_ocaml.txt") lines"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
timeout 120 "$SLA_TEST_SLA" --dump-sa sla/crates/session_blob/tests/session_blob_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/session_blob_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/session_blob_dump.err"; exit 1; }
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/session_blob_harness.mjs") 2> "$EVIDENCE/session_blob_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/session_blob_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/session_blob_harness.mjs" > "$EVIDENCE/session_blob_js.txt" 2> "$EVIDENCE/session_blob_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/session_blob_js.err"; exit 1; }
if diff -u "$EVIDENCE/session_blob_ocaml.txt" "$EVIDENCE/session_blob_js.txt" > "$EVIDENCE/session_blob_js_diff.txt"; then
  echo "JS differential: $(wc -l < "$EVIDENCE/session_blob_js.txt") lines, 0 diff"
else
  echo "FAIL session_blob JS differential"; head -60 "$EVIDENCE/session_blob_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/session_blob/tests/session_blob_harness.sla > "$EVIDENCE/session_blob_sla_raw.txt" 2> "$EVIDENCE/session_blob_sla_stderr.txt"
python3 - "$EVIDENCE/session_blob_sla_raw.txt" "$EVIDENCE/session_blob_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/session_blob_ocaml.txt" "$EVIDENCE/session_blob_sla.txt" > "$EVIDENCE/session_blob_diff.txt"; then
  echo "session_blob differential: PASS ($(wc -l < "$EVIDENCE/session_blob_ocaml.txt") canonical lines, 0 diff)"
else
  echo "session_blob differential: FAIL"
  cat "$EVIDENCE/session_blob_diff.txt"
  exit 1
fi
