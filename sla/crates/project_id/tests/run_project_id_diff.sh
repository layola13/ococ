#!/usr/bin/env bash
# Differential run: OCaml lib/project_id.ml vs SLA port (whole mode).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
SIBLING="$(cd .. && pwd)"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then export SA_STD_PATH="$SIBLING/sci-std"; fi
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-400000000}"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/project_id_vol}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/project_id.ml sla/crates/project_id/tests/project_id_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/project_id.ml" "$WORK/project_id_oracle.ml"
"$WORK/oracle" > "$EVIDENCE/project_id_ocaml.txt"

"$SLA_TEST_SLA" --run-file sla/crates/project_id/tests/project_id_harness.sla > "$EVIDENCE/project_id_sla_raw.txt" 2> "$EVIDENCE/project_id_sla_stderr.txt"
python3 - "$EVIDENCE/project_id_sla_raw.txt" "$EVIDENCE/project_id_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/project_id_ocaml.txt" "$EVIDENCE/project_id_sla.txt" > "$EVIDENCE/project_id_diff.txt"; then
  echo "project_id differential: PASS ($(wc -l < "$EVIDENCE/project_id_ocaml.txt") canonical lines, 0 diff)"
else
  echo "project_id differential: FAIL"
  cat "$EVIDENCE/project_id_diff.txt"
  exit 1
fi
