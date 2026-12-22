#!/usr/bin/env bash
# Differential run: OCaml original (lib/npm_config.ml) vs SLA port
# P2 face210 volume convergence round2: local slim enum
# NpmValue{Null,Bool,Text,Array} replaces imported JsonValue
# (only those variants ever constructed, no external SLA
# consumers; public-surface change approved xiaomao DM 82408),
# json @import -> str_util, entries Vec value threading ->
# &/out-param in place, lookup/registry/config_canon by ref;
# dump-sa 154389 -> 7344 lines (5469191 -> 244210 B, -95.2%),
# probe 9391 (-93.9%), AGGCPY lines 18298 -> 604, fn-size
# over5000 0 -> 0 peak jval_clone 3427 (import) ->
# npm_config_apply_line 764 no raise. Oracle 17 lines sha
# 868dbdb0 double-run identical; JS node --jitless
# --stack-size=8000 @fn-size-error 5000 17/17 0 diff
# byte-identical to oracle and before. Runner gained oracle
# double-run + JS leg + SKIP_NATIVE; native pending bear SA
# rerun (WIP, not PASS).
# (sla/crates/npm_config/src/npm_config.sla). Exit 0 iff canonical outputs are identical.
# Env: OCAMLC (default: home toolchain ocamlc.opt), SLA_TEST_SLA
# (default: ocaml-sci clean-tree test_sla.exe), EVIDENCE dir.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs:$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cp lib/json.ml lib/npm_config.ml sla/crates/npm_config/tests/npm_config_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/npm_config.ml" "$WORK/npm_config_oracle.ml"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/npm_config_ocaml.txt" 2> "$EVIDENCE/npm_config_exn_evidence.txt"
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/npm_config_ocaml2.txt" 2>> "$EVIDENCE/npm_config_exn_evidence.txt"
cmp "$EVIDENCE/npm_config_ocaml.txt" "$EVIDENCE/npm_config_ocaml2.txt" || { echo "ORACLE DOUBLE-RUN DIFF"; exit 1; }
echo "oracle double-run byte-identical: $(wc -l < "$EVIDENCE/npm_config_ocaml.txt") lines"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
timeout 120 "$SLA_TEST_SLA" --dump-sa sla/crates/npm_config/tests/npm_config_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/npm_config_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/npm_config_dump.err"; exit 1; }
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 300 "$SA" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/npm_config_harness.mjs") 2> "$EVIDENCE/npm_config_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/npm_config_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/npm_config_harness.mjs" > "$EVIDENCE/npm_config_js.txt" 2> "$EVIDENCE/npm_config_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/npm_config_js.err"; exit 1; }
if diff -u "$EVIDENCE/npm_config_ocaml.txt" "$EVIDENCE/npm_config_js.txt" > "$EVIDENCE/npm_config_js_diff.txt"; then
  echo "JS differential: $(wc -l < "$EVIDENCE/npm_config_js.txt") lines, 0 diff"
else
  echo "FAIL npm_config JS differential"; head -60 "$EVIDENCE/npm_config_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/npm_config/tests/npm_config_harness.sla > "$EVIDENCE/npm_config_sla_raw.txt" 2> "$EVIDENCE/npm_config_sla_stderr.txt"
python3 - "$EVIDENCE/npm_config_sla_raw.txt" "$EVIDENCE/npm_config_sla.txt" <<'PY'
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

if diff -u "$EVIDENCE/npm_config_ocaml.txt" "$EVIDENCE/npm_config_sla.txt" > "$EVIDENCE/npm_config_diff.txt"; then
  echo "npm_config differential: PASS ($(wc -l < "$EVIDENCE/npm_config_ocaml.txt") canonical lines, 0 diff)"
else
  echo "npm_config differential: FAIL"
  cat "$EVIDENCE/npm_config_diff.txt"
  exit 1
fi
