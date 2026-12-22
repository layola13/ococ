#!/usr/bin/env bash
# Differential run: OCaml lib/session_usage.ml vs SLA port.
# P2 face101 volume convergence: shared su_push_*/
# h_push_* helpers at 15 push sites; dump-sa 71113
# -> 68193 lines (2513702 -> 2405565 B,
# -4.1%/-4.3%), fn-size over5000 0 -> 0 peak
# ms_json_deepcopy 3866. Oracle 52 lines sha
# 39aaa913 double-run identical (ORACLE_ONLY); JS
# node --jitless 52/52 0 diff byte-identical to
# before. Runner paths modernized + ORACLE_ONLY;
# native pending bear SA rerun (WIP, not PASS).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-j}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/session_usage.ml sla/crates/session_usage/tests/session_usage_oracle.ml "$WORK/"
cp sla/crates/session_usage/tests/message_stub.ml "$WORK/message.ml"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/message.ml" "$WORK/session_usage.ml" "$WORK/session_usage_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/session_usage_ocaml.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/session_usage/tests/session_usage_harness.sla > "$EVIDENCE/session_usage_sla_raw.txt" 2> "$EVIDENCE/session_usage_sla_stderr.txt"
python3 - "$EVIDENCE/session_usage_sla_raw.txt" "$EVIDENCE/session_usage_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/session_usage_ocaml.txt" "$EVIDENCE/session_usage_sla.txt" > "$EVIDENCE/session_usage_diff.txt"; then
  echo "session_usage differential: PASS ($(wc -l < "$EVIDENCE/session_usage_ocaml.txt") canonical lines, 0 diff)"
else
  echo "session_usage differential: FAIL"
  cat "$EVIDENCE/session_usage_diff.txt"
  exit 1
fi
