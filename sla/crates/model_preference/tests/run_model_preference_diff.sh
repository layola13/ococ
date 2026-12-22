#!/usr/bin/env bash
# Differential run: OCaml lib/model_preference.ml vs SLA
# model_preference.
# P2 face215 volume convergence round2 (scheme A, xiaomao
# DM 82572, probe relay 82579, widen approved DM 82580):
# local slim recursive MpValue{MNull,MBool,MNum(Str),
# MStr(Str),MArr(Vec<MpValue>),MObj(Vec<MpField>)}/MpField
# replaces JVal/JField; json @import deleted (str_util +
# filename_util only; no external SLA consumers; public
# model_pref_decode/encode types change accordingly).
# Field order/duplicate keys kept, mp_find first-match,
# non-string/empty provider/model/variant entries filtered,
# number raw text kept. Widened decode/encode/pref and
# harness dump/canon/builder value threading -> &
# (single holders, mp_clone_* single clone points).
# dump-sa 152175 -> 25888 lines (5392473 -> 880999 B,
# -83.0%), probe 31708 (-79.2%), AGGCPY lines 17009 ->
# 2564, fn-size over5000 0 -> 0 peak jval_clone 3427
# (import) -> mp_find 3011 no raise. Oracle 30 lines
# sha ab475daa double-run identical; JS node --jitless
# --stack-size=8000 @fn-size-error 5000 30/30 0 diff
# byte-identical to oracle and before. Runner gained
# oracle double-run + JS leg; native pending bear SA
# rerun by xiaomao (WIP, not PASS).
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
FIXDIR="$WORK/fix" "$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" > "$EVIDENCE/model_preference_ocaml2.txt"
cmp "$EVIDENCE/model_preference_ocaml.txt" "$EVIDENCE/model_preference_ocaml2.txt"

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

# JS leg: dump-sa + build-js + node jitless vs oracle.
SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}" \
  timeout 300 "$SLA_TEST_SLA" --dump-sa sla/crates/model_preference/tests/model_preference_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/model_preference_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/model_preference_dump.err"; exit 1; }
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/model_preference_harness.mjs") 2> "$EVIDENCE/model_preference_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/model_preference_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/model_preference_harness.mjs" > "$EVIDENCE/model_preference_js.txt" 2> "$EVIDENCE/model_preference_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/model_preference_js.err"; exit 1; }
if diff -u "$EVIDENCE/model_preference_ocaml.txt" "$EVIDENCE/model_preference_js.txt" > "$EVIDENCE/model_preference_js_diff.txt"; then
  echo "model_preference JS differential: $(wc -l < "$EVIDENCE/model_preference_js.txt") lines, 0 diff"
else
  echo "model_preference JS differential: FAIL"; head -60 "$EVIDENCE/model_preference_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + interp + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
