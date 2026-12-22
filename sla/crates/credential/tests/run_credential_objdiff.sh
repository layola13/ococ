#!/usr/bin/env bash
# credential object-mode differential: oracle (lib/json.ml
# P2 face39 volume convergence: CrStore by-value
# threading -> &CrStore in place (result structs
# drop store field); dump-sa 386680 -> 322501 lines
# (14075771 -> 11629620 B, -16.6%/-17.4%), fn-size
# over5000 0 -> 0 peak fe_requested_schema 4975
# (imported form_elicitation). Oracle 200 lines,
# random cred ids normalized sha 938f9ebe; JS node
# --jitless 200/200 0 diff normalized, identical
# to before. Runner paths/OCAMLLIB modernized +
# ORACLE_ONLY/SKIP_NATIVE; native pending (WIP).
# + lib/credential.ml) vs SLA port compiled natively.
# P2 face168 second convergence: CrValue/CrMetaResult
# metadata Vec<JsonTField> -> lossless packed object text
# (cr_pack_fields/cr_unpack_fields, blank = absent),
# cr_push_field &Vec in-place; dump-sa 282388 -> 246472
# lines (10130269 -> 8787456 B, -12.7%/-13.3%), own cr
# 59771 -> 27159, fn-size over5000 0 peak
# fe_requested_schema 4975 (import), AGGCPY 30316 ->
# 25896. Oracle 200 normalized sha fb26a3ed double-run,
# JS jitless 200/200 0 diff byte-identical to before;
# mcp_remote consumer synced (dump 413076, JS 1029/1029).
# Runner: JS leg + cred-id normalization + toolchain
# probes. WIP: native pending bear SA rerun, not PASS.
# ORACLE_ONLY=1 stops after oracle; SKIP_NATIVE=1 stops
# after oracle + dump-sa + JS.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/credential"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face168-credential}"
if [ -z "${HOME_TC:-}" ]; then
  for cand in "$HOME/workspace/toolchain-ocaml-4.14.1/root/usr" \
              "$HOME/workspace/toolchain/root/usr"; do
    if [ -x "$cand/bin/ocamlc.opt" ]; then HOME_TC="$cand"; break; fi
  done
  HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
fi
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"; OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
probe_tool() {
  for root in "$HOME/workspace/ocaml-sci-merge" \
              "$HOME/workspace/ocaml-sci-js" \
              "$REPO_ROOT/../ocaml-sci-merge" \
              "$HOME/workspace/ocaml-sci" \
              "$REPO_ROOT/../ocaml-sci"; do
    if [ -x "$root/_build/default/$1" ]; then
      echo "$root/_build/default/$1"; return
    fi
  done
  echo "$2"
}
TEST_SLA="${TEST_SLA:-$(probe_tool test/test_sla.exe \
  "$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe")}"
SA="${SA:-$(probe_tool bin/main.exe \
  "$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe")}"
if [ -z "${OCAMLLIB:-}" ]; then
  ocaml_lib="$(dirname "$(dirname "$OCAMLC")")/lib/ocaml"
  if [ -d "$ocaml_lib" ]; then OCAMLLIB="$ocaml_lib";
  else OCAMLLIB="$HOME_TC/lib/ocaml"; fi
fi
export OCAMLLIB
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
normalize() {
  sed -E "s/cred_[0-9a-zA-Z]{26}/cred_#/g" "$1" > "$1.n" && mv "$1.n" "$1"
}
mkdir -p "$EVIDENCE"; WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s); step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
cd "$REPO_ROOT"

step "oracle"
cp lib/json.ml lib/message.ml lib/credential.ml "$WORK/"
cp "$CRATE/tests/credential_oracle.ml" "$WORK/oracle.ml"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma "$WORK/json.ml" "$WORK/message.ml" "$WORK/credential.ml" "$WORK/oracle.ml" > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -5 "$EVIDENCE/oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle.txt" 2> "$EVIDENCE/oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -5 "$EVIDENCE/oracle_err.log"; exit 1; }
normalize "$EVIDENCE/oracle.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/oracle.txt")"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/credential_harness.sla" > "$EVIDENCE/credential_unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/dump.err"; exit 1; }
cp "$EVIDENCE/credential_unit.sa" "$WORK/unit.sa"
step "unit lines: $(wc -l < "$EVIDENCE/credential_unit.sa")"
step "JS leg (dump-sa -> build-js -> node)"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-error 5000 \
  build-js "$EVIDENCE/credential_unit.sa" \
  -o "$EVIDENCE/credential_harness.mjs") \
  2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/buildjs.err"; exit 1; }
timeout 300 node --jitless --stack-size=8000 --max-old-space-size=4096 \
  "$EVIDENCE/credential_harness.mjs" \
  > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/js.err"; exit 1; }
normalize "$EVIDENCE/js.txt"
if diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/js.txt" \
     > "$EVIDENCE/js_diff.txt"; then
  step "JS differential: $(wc -l < "$EVIDENCE/js.txt") lines, 0 diff"
else
  echo "FAIL credential JS differential"
  head -60 "$EVIDENCE/js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native leg pending bear SA rerun (WIP, not PASS)"
  exit 0
fi
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
externs, seen = [], set()
for line in src.splitlines():
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen: seen.add(name); externs.append(line)
m = re.search(r"@main\(\)\s*->\s*(\w+)", src)
sig = m.group(1) if m else "void"
open(sys.argv[2], "w").write("\n".join(["@extern main() -> " + sig] + externs) + "\n")
PY
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" || { echo "RUNTIME FAILED"; tail -5 "$EVIDENCE/runtime.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/sla.txt" 2> "$EVIDENCE/run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/run.err"; exit 1; }
normalize "$EVIDENCE/sla.txt"
step "sla lines: $(wc -l < "$EVIDENCE/sla.txt")"
if diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/sla.txt" > "$EVIDENCE/diff.txt"; then
  echo "PASS credential object-mode differential: $(wc -l < "$EVIDENCE/oracle.txt") lines, 0 diff" | tee "$EVIDENCE/verdict.txt"
else
  echo "FAIL credential object-mode differential" | tee "$EVIDENCE/verdict.txt"; head -40 "$EVIDENCE/diff.txt"; exit 1
fi
step "done"
