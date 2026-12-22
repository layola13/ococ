#!/usr/bin/env bash
# Differential run: OCaml original (lib/tui_slash.ml) vs SLA port
# (sla/crates/tui_slash/src/tui_slash.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
SIBLING="$(cd .. && pwd)"
OCAMLC="${OCAMLC:-$HOME/.opam/5.3.0/bin/ocamlc}"
OCAMLRUN="${OCAMLRUN:-$HOME/.opam/5.3.0/bin/ocamlrun}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then export SA_STD_PATH="$SIBLING/sci-std"; fi
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-400000000}"
EVIDENCE="${EVIDENCE:-$SIBLING/evidence/tui_slash_vol}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp sla/crates/tui_slash/tests/tui_input_face.ml "$WORK/tui_input.ml"
cp lib/tui_slash.ml sla/crates/tui_slash/tests/tui_slash_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" "$WORK/tui_input.ml" "$WORK/tui_slash.ml" "$WORK/tui_slash_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/tui_slash_ocaml.txt" 2> "$EVIDENCE/tui_slash_exn_evidence.txt"

"$SLA_TEST_SLA" --run-file sla/crates/tui_slash/tests/tui_slash_harness.sla > "$EVIDENCE/tui_slash_sla_raw.txt" 2> "$EVIDENCE/tui_slash_sla_stderr.txt"
python3 - "$EVIDENCE/tui_slash_sla_raw.txt" "$EVIDENCE/tui_slash_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/tui_slash_ocaml.txt" "$EVIDENCE/tui_slash_sla.txt" > "$EVIDENCE/tui_slash_diff.txt"; then
  echo "tui_slash differential: PASS ($(wc -l < "$EVIDENCE/tui_slash_ocaml.txt") canonical lines, 0 diff)"
else
  echo "tui_slash differential: FAIL"
  cat "$EVIDENCE/tui_slash_diff.txt"
  exit 1
fi
