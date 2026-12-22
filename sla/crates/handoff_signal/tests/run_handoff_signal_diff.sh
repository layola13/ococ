#!/usr/bin/env bash
# Differential run: OCaml lib/handoff_signal.ml vs SLA port (whole
# mode). Cell-clock scenarios plus system-clock smoke; no filesystem fixtures.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
SIBLING="$(cd .. && pwd)"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
OCAMLRUN="${OCAMLRUN:-$HOME/.opam/5.3.0/bin/ocamlrun}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then export SA_STD_PATH="$SIBLING/sci-std"; fi
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-400000000}"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/handoff_signal_vol}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/handoff_signal.ml sla/crates/handoff_signal/tests/handoff_signal_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" unix.cma "$WORK/handoff_signal.ml" "$WORK/handoff_signal_oracle.ml" > "$EVIDENCE/oracle_build.log" 2>&1
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/handoff_signal_ocaml_raw.txt"
cp "$EVIDENCE/handoff_signal_ocaml_raw.txt" "$EVIDENCE/handoff_signal_ocaml.txt"

"$SLA_TEST_SLA" --run-file sla/crates/handoff_signal/tests/handoff_signal_harness.sla > "$EVIDENCE/handoff_signal_sla_raw.txt" 2> "$EVIDENCE/handoff_signal_sla_stderr.txt"
python3 - "$EVIDENCE/handoff_signal_sla_raw.txt" "$EVIDENCE/handoff_signal_sla.txt" <<'PYEOF2'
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

if diff -u "$EVIDENCE/handoff_signal_ocaml.txt" "$EVIDENCE/handoff_signal_sla.txt" > "$EVIDENCE/handoff_signal_diff.txt"; then
  echo "handoff_signal differential: PASS ($(wc -l < "$EVIDENCE/handoff_signal_ocaml.txt") canonical lines, 0 diff)"
else
  echo "handoff_signal differential: FAIL"
  cat "$EVIDENCE/handoff_signal_diff.txt"
  exit 1
fi
