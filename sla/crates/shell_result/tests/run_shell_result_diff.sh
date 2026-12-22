#!/usr/bin/env bash
# Differential run: OCaml lib/shell_result.ml vs SLA port.
# P2 face224 volume convergence round2: local slim
# SrValue/SrPair replace JsonE/JsonEPair, json
# @import deleted (external consumers
# form_elicitation/session/sqlite_store only use
# sr_g6, signature unchanged; sr_metadata/
# sr_background_metadata/SrNotification.metadata
# types change JsonEPair -> SrPair, scheme A
# xiaomao DM 82914, recon relay 82910, probe relay
# 82924); widened metadata Vec threading to &
# in-place, harness canon/meta_s & single holders;
# dump-sa 145061 -> 13772 lines (5138148 ->
# 467054 B, -90.5%), probe 20496 (-85.9%), AGGCPY
# lines 16569 -> 1151, over5000 0 -> 0 peak
# jval_clone 3427 (import) -> main 2058 no raise,
# oracle 59 sha ce6a0a9c double-run identical, JS
# jitless 59/59 0 diff byte-identical to before,
# runner gained oracle double-run + JS leg; GAPS
# P2-shell_result-2; native pending xiaomao bear SA
# rerun after face223, WIP not PASS.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-n}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/json.ml lib/shell_result.ml sla/crates/shell_result/tests/shell_result_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/shell_result.ml" "$WORK/shell_result_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/shell_result_ocaml.txt"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/shell_result_ocaml2.txt"
cmp "$EVIDENCE/shell_result_ocaml.txt" "$EVIDENCE/shell_result_ocaml2.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi

# JS leg: dump-sa + build-js + node --jitless vs oracle.
SA_BIN="${SA_BIN:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
SA_STD_PATH="$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local" \
  "$SLA_TEST_SLA" --dump-sa sla/crates/shell_result/tests/shell_result_harness.sla \
  > "$WORK/shell_result_unit.sa" 2> "$EVIDENCE/shell_result_dump_stderr.txt"
( ulimit -s unlimited
  SA_STD_PATH="$HOME/workspace/sci" SA_MAX_SOURCE_BYTES=536870912 \
  "$SA_BIN" --fn-size-warn 1 --fn-size-error 5000 build-js \
    "$WORK/shell_result_unit.sa" -o "$WORK/shell_result_harness.mjs" ) \
  2> "$EVIDENCE/shell_result_buildjs_stderr.txt"
node --jitless --stack-size=8000 --max-old-space-size=2048 \
  "$WORK/shell_result_harness.mjs" > "$EVIDENCE/shell_result_js.txt" \
  2> "$EVIDENCE/shell_result_js_stderr.txt"
if diff -u "$EVIDENCE/shell_result_ocaml.txt" "$EVIDENCE/shell_result_js.txt" > "$EVIDENCE/shell_result_js_diff.txt"; then
  echo "shell_result JS: PASS ($(wc -l < "$EVIDENCE/shell_result_js.txt") lines, 0 diff)"
else
  echo "shell_result JS: FAIL"
  cat "$EVIDENCE/shell_result_js_diff.txt"
  exit 1
fi

if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/shell_result/tests/shell_result_harness.sla > "$EVIDENCE/shell_result_sla_raw.txt" 2> "$EVIDENCE/shell_result_sla_stderr.txt"
python3 - "$EVIDENCE/shell_result_sla_raw.txt" "$EVIDENCE/shell_result_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/shell_result_ocaml.txt" "$EVIDENCE/shell_result_sla.txt" > "$EVIDENCE/shell_result_diff.txt"; then
  echo "shell_result differential: PASS ($(wc -l < "$EVIDENCE/shell_result_ocaml.txt") canonical lines, 0 diff)"
else
  echo "shell_result differential: FAIL"
  cat "$EVIDENCE/shell_result_diff.txt"
  exit 1
fi
