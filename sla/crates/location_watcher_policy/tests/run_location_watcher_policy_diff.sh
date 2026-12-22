#!/usr/bin/env bash
# Differential run: OCaml original (lib/location_watcher_policy.ml
# P2 face99 volume convergence: shared lwp_push_*/
# h_push_* helpers at 29 push sites; dump-sa 80980
# -> 79085 lines (2936929 -> 2868299 B,
# -2.3%/-2.3%), fn-size over5000 0 -> 0 peak
# step_recompute 3873. Oracle 14 lines sha
# 3797287c double-run identical (ORACLE_ONLY); JS
# node --jitless 14/14 0 diff byte-identical to
# before. Runner paths modernized + ORACLE_ONLY;
# native pending bear SA rerun (WIP, not PASS).
# over Plugin_transform.State face + lib/json.ml) vs SLA port.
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

cp lib/json.ml lib/location_watcher_policy.ml "$WORK/"
cp sla/crates/location_watcher_policy/tests/plugin_transform_face.ml "$WORK/plugin_transform.ml"
cp sla/crates/location_watcher_policy/tests/location_watcher_policy_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/plugin_transform.ml" \
  "$WORK/location_watcher_policy.ml" "$WORK/location_watcher_policy_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/location_watcher_policy_ocaml.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/location_watcher_policy/tests/location_watcher_policy_harness.sla > "$EVIDENCE/location_watcher_policy_sla_raw.txt" 2> "$EVIDENCE/location_watcher_policy_sla_stderr.txt"
python3 - "$EVIDENCE/location_watcher_policy_sla_raw.txt" "$EVIDENCE/location_watcher_policy_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/location_watcher_policy_ocaml.txt" "$EVIDENCE/location_watcher_policy_sla.txt" > "$EVIDENCE/location_watcher_policy_diff.txt"; then
  echo "location_watcher_policy differential: PASS ($(wc -l < "$EVIDENCE/location_watcher_policy_ocaml.txt") canonical lines, 0 diff)"
else
  echo "location_watcher_policy differential: FAIL"
  cat "$EVIDENCE/location_watcher_policy_diff.txt"
  exit 1
fi
