#!/usr/bin/env bash
# Differential run: OCaml stdlib Filename/String vs SLA model_preference.
# P2 face80 volume convergence: shared mp_push_*/
# h_push_* helpers at 33 push sites; dump-sa 170848
# -> 163856 lines (6068162 -> 5814902 B,
# -4.1%/-4.2%), fn-size over5000 0 -> 0 peak
# jsonm_object_fields 3445. Oracle 30 lines sha
# ab475daa double-run identical (ORACLE_ONLY); JS
# node --jitless 30/30 0 diff byte-identical to
# before. Runner paths modernized + ORACLE_ONLY;
# native pending bear SA rerun (WIP, not PASS).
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

cp lib/json.ml lib/global_paths.ml lib/model_preference.ml sla/crates/model_preference/tests/model_preference_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/global_paths.ml" "$WORK/model_preference.ml" "$WORK/model_preference_oracle.ml"
mkdir -p "$WORK/fix"
FIXDIR="$WORK/fix" "$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/model_preference_ocaml.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
FIXDIR="$WORK/fix" "$SLA_TEST_SLA" --run-file sla/crates/model_preference/tests/model_preference_harness.sla > "$EVIDENCE/model_preference_sla_raw.txt" 2> "$EVIDENCE/model_preference_sla_stderr.txt"
python3 - "$EVIDENCE/model_preference_sla_raw.txt" "$EVIDENCE/model_preference_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/model_preference_ocaml.txt" "$EVIDENCE/model_preference_sla.txt" > "$EVIDENCE/model_preference_diff.txt"; then
  echo "model_preference differential: PASS ($(wc -l < "$EVIDENCE/model_preference_ocaml.txt") canonical lines, 0 diff)"
else
  echo "model_preference differential: FAIL"
  cat "$EVIDENCE/model_preference_diff.txt"
  exit 1
fi
