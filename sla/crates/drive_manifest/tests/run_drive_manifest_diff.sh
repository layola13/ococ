#!/usr/bin/env bash
# Differential run: OCaml lib/drive_manifest.ml vs SLA
# drive_manifest.
# P2 face216 volume convergence round2 (scheme A, xiaomao
# DM 82613, recon relay 82620, probe relay 82623): local
# slim recursive DmValue{DNull,DBool,DNum(Str),DStr(Str),
# DArr(Vec<DmValue>),DObj(Vec<DmField>)}/DmField replaces
# JVal/JField; json @import deleted (str_util + env_util
# + filename_util only; no external SLA consumers;
# DriveRead::DriveParsed / drive_decode_json types change
# accordingly). dm_find first-match, number raw text
# preserved for ocaml_int_of_string_opt, error reasons
# and message text unchanged. Widened decode/resolve/env
# and harness dump/builder value threading -> & (single
# holders, dm_clone_env single clone point).
# dump-sa 150154 -> 25377 lines (5310192 -> 856083 B,
# -83.1%), probe 29685 (-80.2%), AGGCPY lines 17860 ->
# 3264, fn-size over5000 0 -> 0 peak jval_clone 3427
# (import) -> dm_find 3011 no raise. Oracle 59 lines
# sha ad50b8f7 double-run identical; JS node --jitless
# --stack-size=8000 @fn-size-error 5000 59 lines, 0 diff
# vs oracle after $FIX prefix normalization,
# byte-identical to the before run. Runner gained
# oracle double-run + JS leg; native pending bear SA
# rerun by xiaomao (WIP, not PASS).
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

cp lib/json.ml lib/drive_manifest.ml sla/crates/drive_manifest/tests/drive_manifest_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/drive_manifest.ml" "$WORK/drive_manifest_oracle.ml"
mkdir -p "$WORK/fix"
FIXDIR="$WORK/fix" "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/drive_manifest_ocaml_raw.txt"
python3 - "$WORK/fix" "$EVIDENCE/drive_manifest_ocaml_raw.txt" "$EVIDENCE/drive_manifest_ocaml.txt" <<'PYEOF'
import sys
fix = sys.argv[1]
data = open(sys.argv[2], encoding="utf-8").read().replace(fix, "$FIX")
open(sys.argv[3], "w", encoding="utf-8", newline="").write(data)
PYEOF
mkdir -p "$WORK/fix2"
FIXDIR="$WORK/fix2" "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/drive_manifest_ocaml_raw2.txt"
python3 - "$WORK/fix2" "$EVIDENCE/drive_manifest_ocaml_raw2.txt" "$EVIDENCE/drive_manifest_ocaml2.txt" <<'PYEOF'
import sys
fix = sys.argv[1]
data = open(sys.argv[2], encoding="utf-8").read().replace(fix, "$FIX")
open(sys.argv[3], "w", encoding="utf-8", newline="").write(data)
PYEOF
cmp "$EVIDENCE/drive_manifest_ocaml.txt" "$EVIDENCE/drive_manifest_ocaml2.txt"

export FIXDIR="$WORK/fix"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/drive_manifest/tests/drive_manifest_harness.sla > "$EVIDENCE/drive_manifest_sla_raw.txt" 2> "$EVIDENCE/drive_manifest_sla_stderr.txt"
python3 - "$EVIDENCE/drive_manifest_sla_raw.txt" "$EVIDENCE/drive_manifest_sla.txt" <<'PY'
import os, sys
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
open(sys.argv[2], "w", encoding="utf-8", newline="").write("".join(out).replace(os.environ["FIXDIR"], "$FIX"))
PY

if diff -u "$EVIDENCE/drive_manifest_ocaml.txt" "$EVIDENCE/drive_manifest_sla.txt" > "$EVIDENCE/drive_manifest_diff.txt"; then
  echo "drive_manifest differential: PASS ($(wc -l < "$EVIDENCE/drive_manifest_ocaml.txt") canonical lines, 0 diff)"
else
  echo "drive_manifest differential: FAIL"
  cat "$EVIDENCE/drive_manifest_diff.txt"
  exit 1
fi

# JS leg: dump-sa + build-js + node jitless vs oracle
# ($FIX prefix normalized on both sides).
SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}" \
  timeout 300 "$SLA_TEST_SLA" --dump-sa sla/crates/drive_manifest/tests/drive_manifest_harness.sla > "$WORK/unit.sa" 2> "$EVIDENCE/drive_manifest_dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/drive_manifest_dump.err"; exit 1; }
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/drive_manifest_harness.mjs") 2> "$EVIDENCE/drive_manifest_buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/drive_manifest_buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/drive_manifest_harness.mjs" > "$EVIDENCE/drive_manifest_js_raw.txt" 2> "$EVIDENCE/drive_manifest_js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/drive_manifest_js.err"; exit 1; }
python3 - "$WORK/fix" "$EVIDENCE/drive_manifest_js_raw.txt" "$EVIDENCE/drive_manifest_js.txt" <<'PYEOF'
import sys
fix = sys.argv[1]
data = open(sys.argv[2], encoding="utf-8").read().replace(fix, "$FIX").replace("/fix", "$FIX")
open(sys.argv[3], "w", encoding="utf-8", newline="").write(data)
PYEOF
if diff -u "$EVIDENCE/drive_manifest_ocaml.txt" "$EVIDENCE/drive_manifest_js.txt" > "$EVIDENCE/drive_manifest_js_diff.txt"; then
  echo "drive_manifest JS differential: $(wc -l < "$EVIDENCE/drive_manifest_js.txt") lines, 0 diff (FIX-normalized)"
else
  echo "drive_manifest JS differential: FAIL"; head -60 "$EVIDENCE/drive_manifest_js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + interp + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
