#!/usr/bin/env bash
# Differential run: OCaml original (lib/verbosity.ml) vs SLA port
# P2 face227 volume convergence round2: local slim
# VbValue/VbField replace JsonB/JsonBField, json
# @import deleted (no external SLA consumers;
# verbosity_decide/default parameter types change
# Option<JsonB> -> &Option<VbValue>, scheme A
# baseline relay 82994, probe relay 82998);
# vb_find_present first-match presence mirror of
# jsonb_find (explicit null counts present);
# widened has/decide/default to &Option<VbValue>,
# harness holders + fld_push in-place; dump-sa
# 142696 -> 13770 lines (5049076 -> 463305 B,
# -90.4%), probe 17989 (-87.4%), AGGCPY lines
# 16645 -> 1455, over5000 0 -> 0 peak json_opt_at
# 4888 (harness) -> json_opt_at 4888 no raise,
# oracle 58 sha 9f61ffcb double-run identical, JS
# jitless 58/58 0 diff byte-identical to before,
# runner gained oracle double-run + JS leg; GAPS
# P2-verbosity-2; native pending xiaomao bear SA
# rerun after face226, WIP not PASS.
# (sla/crates/verbosity/src/verbosity.sla). Exit 0 iff canonical outputs are identical.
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

cp lib/verbosity.ml lib/json.ml sla/crates/verbosity/tests/verbosity_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/verbosity.ml" "$WORK/verbosity_oracle.ml"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/verbosity_ocaml.txt" 2> "$EVIDENCE/verbosity_exn_evidence.txt"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/verbosity_ocaml2.txt"
cmp "$EVIDENCE/verbosity_ocaml.txt" "$EVIDENCE/verbosity_ocaml2.txt" \
  || { echo "ORACLE DOUBLE-RUN MISMATCH"; exit 1; }

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
# dump-sa + JS leg: build-js + node jitless vs oracle.
SA_STD_PATH="${SA_STD_PATH_DUMP:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}" \
  timeout 300 "$SLA_TEST_SLA" --dump-sa sla/crates/verbosity/tests/verbosity_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP-SA FAILED"; tail -5 "$EVIDENCE/dump.err"; exit 1; }
echo "dump-sa lines: $(wc -l < "$WORK/unit.sa")"
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/verbosity_harness.mjs") 2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/verbosity_harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/js.err"; exit 1; }
if diff -u "$EVIDENCE/verbosity_ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
  echo "verbosity JS differential: $(wc -l < "$EVIDENCE/js.txt") lines, 0 diff"
else
  echo "verbosity JS differential: FAIL"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/verbosity/tests/verbosity_harness.sla > "$EVIDENCE/verbosity_sla_raw.txt" 2> "$EVIDENCE/verbosity_sla_stderr.txt"
python3 - "$EVIDENCE/verbosity_sla_raw.txt" "$EVIDENCE/verbosity_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/verbosity_ocaml.txt" "$EVIDENCE/verbosity_sla.txt" > "$EVIDENCE/verbosity_diff.txt"; then
  echo "verbosity differential: PASS ($(wc -l < "$EVIDENCE/verbosity_ocaml.txt") canonical lines, 0 diff)"
else
  echo "verbosity differential: FAIL"
  cat "$EVIDENCE/verbosity_diff.txt"
  exit 1
fi
