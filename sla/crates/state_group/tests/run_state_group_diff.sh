#!/usr/bin/env bash
# Differential run: OCaml original (lib/state_group.ml) vs SLA port
# P2 face105 volume convergence: shared sg_push_*/
# h_push_* helpers at 21 push sites; dump-sa 41899
# -> 39613 lines (1500503 -> 1415710 B,
# -5.5%/-5.7%), fn-size over5000 0 -> 0 peak part1c
# 3707. Oracle 25 lines sha cb5aa990 double-run
# identical (ORACLE_ONLY); JS node --jitless 25/25
# 0 diff byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear SA
# rerun (WIP, not PASS).
# (sla/crates/state_group/src/state_group.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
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

cp lib/state_group.ml sla/crates/state_group/tests/state_group_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" "$WORK/state_group.ml" "$WORK/state_group_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/state_group_ocaml.txt" 2> "$EVIDENCE/state_group_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/state_group/tests/state_group_harness.sla > "$EVIDENCE/state_group_sla_raw.txt" 2> "$EVIDENCE/state_group_sla_stderr.txt"
python3 - "$EVIDENCE/state_group_sla_raw.txt" "$EVIDENCE/state_group_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/state_group_ocaml.txt" "$EVIDENCE/state_group_sla.txt" > "$EVIDENCE/state_group_diff.txt"; then
  echo "state_group differential: PASS ($(wc -l < "$EVIDENCE/state_group_ocaml.txt") canonical lines, 0 diff)"
else
  echo "state_group differential: FAIL"
  cat "$EVIDENCE/state_group_diff.txt"
  exit 1
fi
