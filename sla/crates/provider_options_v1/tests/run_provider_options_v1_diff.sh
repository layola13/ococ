#!/usr/bin/env bash
# Differential run: OCaml stdlib Filename/String vs SLA provider_options_v1.
# P2 face81 volume convergence: shared po_push_*/
# h_push_* helpers at 27 push sites; dump-sa 168933
# -> 165222 lines (5997105 -> 5862269 B,
# -2.2%/-2.2%), fn-size over5000 0 -> 0 peak main
# 3506. Oracle 22 lines sha db508bb7 double-run
# identical (ORACLE_ONLY); JS node --jitless 22/22
# 0 diff byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear SA
# rerun (WIP, not PASS).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-c}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/json.ml lib/provider_options_v1.ml sla/crates/provider_options_v1/tests/provider_options_v1_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/provider_options_v1.ml" "$WORK/provider_options_v1_oracle.ml"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/provider_options_v1_ocaml.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/provider_options_v1/tests/provider_options_v1_harness.sla > "$EVIDENCE/provider_options_v1_sla_raw.txt" 2> "$EVIDENCE/provider_options_v1_sla_stderr.txt"
python3 - "$EVIDENCE/provider_options_v1_sla_raw.txt" "$EVIDENCE/provider_options_v1_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/provider_options_v1_ocaml.txt" "$EVIDENCE/provider_options_v1_sla.txt" > "$EVIDENCE/provider_options_v1_diff.txt"; then
  echo "provider_options_v1 differential: PASS ($(wc -l < "$EVIDENCE/provider_options_v1_ocaml.txt") canonical lines, 0 diff)"
else
  echo "provider_options_v1 differential: FAIL"
  cat "$EVIDENCE/provider_options_v1_diff.txt"
  exit 1
fi
