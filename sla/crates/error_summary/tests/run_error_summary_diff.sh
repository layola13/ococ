#!/usr/bin/env bash
# Differential run: OCaml lib/error_summary.ml vs SLA port (whole mode).
# The oracle compiles the original lib/error_summary.ml against the
# `json` type extracted verbatim from lib/message.ml (lines 64-71;
# the full message.ml module closure is a later slice). The cyclic
# case evidence goes to error_summary_cycle_evidence.txt (stderr).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
SIBLING="$(cd .. && pwd)"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
OCAMLRUN="${OCAMLRUN:-$HOME/.opam/5.3.0/bin/ocamlrun}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then export SA_STD_PATH="$SIBLING/sci-std"; fi
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-400000000}"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/error_summary_vol}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

{
  echo "(* json type extracted verbatim from lib/message.ml lines 64-71 *)"
  sed -n '64,71p' lib/message.ml
} > "$WORK/message.ml"
grep -q "type json =" "$WORK/message.ml"
grep -q "Object of (string \* json) list" "$WORK/message.ml"
cp lib/error_summary.ml sla/crates/error_summary/tests/error_summary_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" "$WORK/message.ml" "$WORK/error_summary.ml" "$WORK/error_summary_oracle.ml" > "$EVIDENCE/oracle_build.log" 2>&1
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/error_summary_ocaml_raw.txt" 2> "$EVIDENCE/error_summary_cycle_evidence.txt"
cp "$EVIDENCE/error_summary_ocaml_raw.txt" "$EVIDENCE/error_summary_ocaml.txt"

"$SLA_TEST_SLA" --run-file sla/crates/error_summary/tests/error_summary_harness.sla > "$EVIDENCE/error_summary_sla_raw.txt" 2> "$EVIDENCE/error_summary_sla_stderr.txt"
python3 - "$EVIDENCE/error_summary_sla_raw.txt" "$EVIDENCE/error_summary_sla.txt" <<'PYEOF2'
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
PYEOF2

if diff -u "$EVIDENCE/error_summary_ocaml.txt" "$EVIDENCE/error_summary_sla.txt" > "$EVIDENCE/error_summary_diff.txt"; then
  echo "error_summary differential: PASS ($(wc -l < "$EVIDENCE/error_summary_ocaml.txt") canonical lines, 0 diff)"
else
  echo "error_summary differential: FAIL"
  cat "$EVIDENCE/error_summary_diff.txt"
  exit 1
fi
