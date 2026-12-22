#!/usr/bin/env bash
# Differential run: OCaml lib/web_bundle.ml vs SLA port (whole
# mode). Pure embedded data; no filesystem fixtures.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
SIBLING="$(cd .. && pwd)"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
OCAMLRUN="${OCAMLRUN:-$HOME/.opam/5.3.0/bin/ocamlrun}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then export SA_STD_PATH="$SIBLING/sci-std"; fi
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-400000000}"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/web_bundle_vol}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp sla/crates/web_bundle/tests/oracle_src/web_bundle.ml sla/crates/web_bundle/tests/oracle_web_bundle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" "$WORK/web_bundle.ml" "$WORK/oracle_web_bundle.ml" > "$EVIDENCE/oracle_build.log" 2>&1
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/web_bundle_ocaml_raw.txt"
cp "$EVIDENCE/web_bundle_ocaml_raw.txt" "$EVIDENCE/web_bundle_ocaml.txt"

"$SLA_TEST_SLA" --run-file sla/crates/web_bundle/tests/web_bundle_harness.sla > "$EVIDENCE/web_bundle_sla_raw.txt" 2> "$EVIDENCE/web_bundle_sla_stderr.txt"
python3 - "$EVIDENCE/web_bundle_sla_raw.txt" "$EVIDENCE/web_bundle_sla.txt" <<'PYEOF2'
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

if diff -u "$EVIDENCE/web_bundle_ocaml.txt" "$EVIDENCE/web_bundle_sla.txt" > "$EVIDENCE/web_bundle_diff.txt"; then
  echo "web_bundle differential: PASS ($(wc -l < "$EVIDENCE/web_bundle_ocaml.txt") canonical lines, 0 diff)"
else
  echo "web_bundle differential: FAIL"
  cat "$EVIDENCE/web_bundle_diff.txt"
  exit 1
fi
