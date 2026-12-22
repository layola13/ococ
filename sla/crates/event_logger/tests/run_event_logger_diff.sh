#!/usr/bin/env bash
# Differential run: OCaml original (lib/event_logger.ml) vs SLA port
# P2 face88 volume convergence: shared elp_push_*/
# h_push_* helpers at 15 push sites +
# el_push_field/json/delivery -> &Vec in place;
# dump-sa 160066 -> 158943 lines (5674596 ->
# 5632914 B, -0.7%/-0.7%), fn-size over5000 0 -> 0
# peak jsonm_object_fields 3445. Oracle 29 lines
# sha 8e2a38e1 double-run identical (ORACLE_ONLY);
# JS node --jitless 29/29 0 diff byte-identical.
# Runner paths modernized + ORACLE_ONLY; native
# pending bear SA rerun (WIP, not PASS).
# (sla/crates/event_logger/src/event_logger.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/event_logger.ml lib/json.ml sla/crates/event_logger/tests/event_logger_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/event_logger.ml" "$WORK/event_logger_oracle.ml"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/event_logger_ocaml.txt" 2> "$EVIDENCE/event_logger_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/event_logger/tests/event_logger_harness.sla > "$EVIDENCE/event_logger_sla_raw.txt" 2> "$EVIDENCE/event_logger_sla_stderr.txt"
python3 - "$EVIDENCE/event_logger_sla_raw.txt" "$EVIDENCE/event_logger_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/event_logger_ocaml.txt" "$EVIDENCE/event_logger_sla.txt" > "$EVIDENCE/event_logger_diff.txt"; then
  echo "event_logger differential: PASS ($(wc -l < "$EVIDENCE/event_logger_ocaml.txt") canonical lines, 0 diff)"
else
  echo "event_logger differential: FAIL"
  cat "$EVIDENCE/event_logger_diff.txt"
  exit 1
fi
