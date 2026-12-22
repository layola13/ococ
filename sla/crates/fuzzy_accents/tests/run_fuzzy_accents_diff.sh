#!/usr/bin/env bash
# Differential run: OCaml lib/fuzzy_accents.ml vs SLA port (whole
# mode). Pure embedded data; no filesystem fixtures.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
SIBLING="$(cd .. && pwd)"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
OCAMLRUN="${OCAMLRUN:-$HOME/.opam/5.3.0/bin/ocamlrun}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then export SA_STD_PATH="$SIBLING/sci-std"; fi
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-400000000}"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/fuzzy_accents_vol}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/fuzzy_accents.ml sla/crates/fuzzy_accents/tests/fuzzy_accents_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" "$WORK/fuzzy_accents.ml" "$WORK/fuzzy_accents_oracle.ml" > "$EVIDENCE/oracle_build.log" 2>&1
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/fuzzy_accents_ocaml_raw.txt"
cp "$EVIDENCE/fuzzy_accents_ocaml_raw.txt" "$EVIDENCE/fuzzy_accents_ocaml.txt"

"$SLA_TEST_SLA" --run-file sla/crates/fuzzy_accents/tests/fuzzy_accents_harness.sla > "$EVIDENCE/fuzzy_accents_sla_raw.txt" 2> "$EVIDENCE/fuzzy_accents_sla_stderr.txt"
python3 - "$EVIDENCE/fuzzy_accents_sla_raw.txt" "$EVIDENCE/fuzzy_accents_sla.txt" <<'PYEOF2'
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

if diff -u "$EVIDENCE/fuzzy_accents_ocaml.txt" "$EVIDENCE/fuzzy_accents_sla.txt" > "$EVIDENCE/fuzzy_accents_diff.txt"; then
  echo "fuzzy_accents differential: PASS ($(wc -l < "$EVIDENCE/fuzzy_accents_ocaml.txt") canonical lines, 0 diff)"
else
  echo "fuzzy_accents differential: FAIL"
  cat "$EVIDENCE/fuzzy_accents_diff.txt"
  exit 1
fi
