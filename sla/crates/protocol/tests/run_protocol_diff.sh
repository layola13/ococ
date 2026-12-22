#!/usr/bin/env bash
# Differential run: OCaml lib/protocol.ml (tests/oracle_src copy)
# vs SLA port (whole mode). The oracle dumps the full route,
# event and error tables plus matching probes.
# Env: OCAMLC, OCAMLRUN, SLA_TEST_SLA, EVIDENCE.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
SIBLING="$(cd .. && pwd)"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
OCAMLRUN="${OCAMLRUN:-$HOME/.opam/5.3.0/bin/ocamlrun}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then export SA_STD_PATH="$SIBLING/sci-std"; fi
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-400000000}"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/protocol_vol}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp sla/crates/protocol/tests/oracle_src/protocol.ml sla/crates/protocol/tests/oracle_protocol.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" "$WORK/protocol.ml" "$WORK/oracle_protocol.ml" > "$EVIDENCE/oracle_build.log" 2>&1
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/protocol_ocaml.txt" 2> "$EVIDENCE/protocol_oracle_err.log"

"$SLA_TEST_SLA" --run-file sla/crates/protocol/tests/protocol_harness.sla > "$EVIDENCE/protocol_sla_raw.txt" 2> "$EVIDENCE/protocol_sla_stderr.txt"
python3 - "$EVIDENCE/protocol_sla_raw.txt" "$EVIDENCE/protocol_sla.txt" <<'PYEOF2'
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

if diff -u "$EVIDENCE/protocol_ocaml.txt" "$EVIDENCE/protocol_sla.txt" > "$EVIDENCE/protocol_diff.txt"; then
  echo "protocol differential: PASS ($(wc -l < "$EVIDENCE/protocol_ocaml.txt") lines, 0 diff)"
else
  echo "protocol differential: FAIL"
  cat "$EVIDENCE/protocol_diff.txt"
  exit 1
fi
