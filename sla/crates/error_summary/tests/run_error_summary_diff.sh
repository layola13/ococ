#!/usr/bin/env bash
# Differential run for the error_summary crate (C/J cases):
# P2 face102 volume convergence: shared es_push_*/
# h_push_* helpers at 21 push sites; dump-sa 61061
# -> 55630 lines (2136698 -> 1942269 B,
# -8.9%/-9.1%), fn-size over5000 0 -> 0 peak
# ms_json_deepcopy 3866. Oracle 20 lines sha
# 9513ebb2 double-run identical (ORACLE_ONLY); JS
# node --jitless 20/20 0 diff byte-identical to
# before. Runner paths modernized + ORACLE_ONLY;
# native pending bear SA rerun (WIP, not PASS).
# OCaml originals vs SLA port. The oracle compiles the original
# lib/error_summary.ml against the `json` type extracted verbatim
# from lib/message.ml (lines 64-71; the full message.ml module
# closure is a later slice). Exit 0 iff canonical outputs match.
# Env: OCAMLC, SLA_TEST_SLA, EVIDENCE (see run_model_ref_diff.sh).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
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
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" "$WORK/message.ml" "$WORK/error_summary.ml" "$WORK/error_summary_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/error_summary_ocaml.txt" 2> "$EVIDENCE/error_summary_cycle_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/error_summary/tests/error_summary_harness.sla > "$EVIDENCE/error_summary_sla_raw.txt" 2> "$EVIDENCE/error_summary_sla_stderr.txt"
python3 - "$EVIDENCE/error_summary_sla_raw.txt" "$EVIDENCE/error_summary_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/error_summary_ocaml.txt" "$EVIDENCE/error_summary_sla.txt" > "$EVIDENCE/error_summary_diff.txt"; then
  echo "error_summary differential: PASS ($(wc -l < "$EVIDENCE/error_summary_ocaml.txt") canonical lines, 0 diff)"
else
  echo "error_summary differential: FAIL"
  cat "$EVIDENCE/error_summary_diff.txt"
  exit 1
fi
