#!/usr/bin/env bash
# P2 face239 third convergence (scheme A, recon
# relay 83629, xiaomao DM 83638, baseline relay
# 83649, probe relay 83660): local slim
# SwValue/SwField + JSONC parser/render/find/
# clone/exact float bits chain replacing the
# json crate JsonT/JsonTField/jsonm_parse/
# jsonm_to_string/json_find_in_fields/
# json_t_clone/jsone_parse_number_bits; json
# @import deleted (f64 bits via float_bits_util
# import, harness synced). No external SLA
# @import consumers of store_wiring. Widening
# direct-scan scalar accessors hit unsupported
# match &place binding (dump rc2) and was
# reverted; probe is final.
# dump-sa 300762 -> 202966 lines (10862342 ->
# 7249585 B, -32.5%), AGGCPY lines 25242 ->
# 13245, over5000 0 -> 0 peak sw_push_disk 4381
# unchanged no raise, oracle 533 sha 7b29200e
# double-run identical, JS jitless 533/533
# 0 diff byte-identical to before.
# GAPS P2-store_wiring-3; native pending xiaomao
# bear SA rerun after face238, WIP not PASS.
# store_wiring object-mode differential (AD8): OCaml oracle (run
# P2 face178 second volume convergence: credential
# metadata / instruction-entry json / legacy entries
# Vec<JsonTField>/JsonT by value -> lossless packed
# JsonT text (probe meta single cut 357070 ->
# 309134 lines, -13.4%); dump-sa 357070 -> 300762
# lines (12970404 -> 10862342 B, -15.8%/-16.3%),
# fn-size over5000 0 -> 0 peak sw_open_store 4653
# -> sw_push_disk 4381. Oracle 533 lines sha
# 7b29200e (runner double-run byte-identical); JS
# leg via this runner 533/533 0 diff byte-identical
# to before. Native pending bear SA rerun (WIP).
# twice, byte-identical) vs SLA port via dump-sa -> build-js
# -> node (JS leg) and, unless SKIP_NATIVE=1, dump-sa ->
# build-asm --object + runtime -> ld -> run (native leg,
# xiaomao bear-SA rerun). FN_SIZE default 5000.
# ORACLE_ONLY=1 stops after oracle leg. Oracle runs in a
# fresh fixed CWD (/tmp/swcwd/CWD, basename feeds the O15
# slug line) with sqlite wrap/sig scripts; JS/native legs
# run in the same fresh CWD.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/store_wiring"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face239-store_wiring}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-536870912}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d "$EVIDENCE/.work.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/credential.ml" \
   "$REPO_ROOT/lib/store_wiring.ml" "$WORK/"
cp "$CRATE/tests/stubs/message.ml" "$CRATE/tests/stubs/session.ml" \
   "$CRATE/tests/stubs/session_store.ml" "$CRATE/tests/stubs/sqlite_store.ml" \
   "$CRATE/tests/stubs/migrations.ml" "$CRATE/tests/stubs/global_paths.ml" \
   "$WORK/"
cp "$CRATE/tests/store_wiring_oracle.ml" "$WORK/"
cat > "$WORK/wrap.sh" <<'WEOF'
#!/bin/sh
printf '%s\n' "$*" >> argv.log
exec /usr/bin/sqlite3 "$@"
WEOF
cat > "$WORK/sig.sh" <<'WEOF'
#!/bin/sh
kill -SEGV $$
WEOF
chmod +x "$WORK/wrap.sh" "$WORK/sig.sh"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/message.ml" "$WORK/credential.ml" \
  "$WORK/session.ml" "$WORK/session_store.ml" "$WORK/sqlite_store.ml" \
  "$WORK/global_paths.ml" "$WORK/migrations.ml" \
  "$WORK/store_wiring.ml" "$WORK/store_wiring_oracle.ml" \
  > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -30 "$EVIDENCE/oracle_build.log"; exit 1; }
for i in 1 2; do
  rm -rf /tmp/swcwd
  mkdir -p /tmp/swcwd/CWD
  cp "$WORK/wrap.sh" "$WORK/sig.sh" /tmp/swcwd/CWD/
  (cd /tmp/swcwd/CWD && timeout 120 "$OCAMLRUN" "$WORK/oracle" \
    > "$EVIDENCE/ocaml$i.txt" 2> "$EVIDENCE/oracle_err$i.log") \
    || { echo "ORACLE RUN FAILED $i"; tail -5 "$EVIDENCE/oracle_err$i.log"; exit 1; }
done
cp "$EVIDENCE/ocaml1.txt" "$EVIDENCE/ocaml.txt"
diff -q "$EVIDENCE/ocaml1.txt" "$EVIDENCE/ocaml2.txt" > /dev/null \
  || { echo "FAIL oracle not byte-identical x2"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/ocaml.txt") (byte-identical x2)"
[ -s "$EVIDENCE/ocaml.txt" ] || { echo "ORACLE EMPTY"; exit 1; }
if [ "${ORACLE_ONLY:-0}" = "1" ]; then
  echo "ORACLE_ONLY: stopping after oracle leg (WIP, not PASS)"; exit 0
fi

step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/store_wiring_harness.sla" \
  > "$EVIDENCE/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP FAILED"; grep -v fn-size-guard "$EVIDENCE/dump.err" | head -5; exit 1; }
step "unit lines: $(wc -l < "$EVIDENCE/unit.sa")"
step "JS leg (build-js -> node)"
(ulimit -s unlimited; timeout 600 "$SA" --fn-size-warn 1 \
   --fn-size-error "${FN_SIZE:-5000}" \
   build-js "$EVIDENCE/unit.sa" -o "$EVIDENCE/harness.mjs") \
  2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; grep -v "fn-size-guard: warning" "$EVIDENCE/buildjs.err" | tail -5; exit 1; }
peak=$(grep -o "has [0-9]* instructions" "$EVIDENCE/buildjs.err" \
  | grep -o "[0-9]*" | sort -n | tail -1)
step "fn-size peak: ${peak:-0} (guard ${FN_SIZE:-5000})"
rm -rf /tmp/swcwd
mkdir -p /tmp/swcwd/CWD
(cd /tmp/swcwd/CWD && timeout 600 node --jitless --stack-size=8000 \
  --max-old-space-size=2048 "$EVIDENCE/harness.mjs" \
  > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err")
js_rc=$?
js_lines=$(wc -l < "$EVIDENCE/js.txt")
oracle_lines=$(wc -l < "$EVIDENCE/ocaml.txt")
if [ "$js_rc" -eq 0 ] && [ "$js_lines" -eq "$oracle_lines" ]; then
  if diff -u "$EVIDENCE/ocaml.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
    step "JS differential: $js_lines lines, 0 diff"
  else
    echo "FAIL JS differential"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
  fi
else
  head -n "$js_lines" "$EVIDENCE/ocaml.txt" > "$WORK/prefix.txt"
  if diff -u "$WORK/prefix.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
    step "JS differential: PREFIX $js_lines/$oracle_lines lines, 0 diff; node rc=$js_rc (WIP, not PASS)"
  else
    echo "FAIL JS differential (prefix)"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
  fi
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then
  echo "SKIP_NATIVE: oracle + dump-sa + JS verified; native pending xiaomao bear SA rerun (WIP, not PASS)"
  exit 0
fi

cp "$EVIDENCE/unit.sa" "$WORK/unit.sa"
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
externs, seen = [], set()
for line in src.splitlines():
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen: seen.add(name); externs.append(line)
m = re.search(r"@main\(\)\s*->\s*(\w+)", src)
sig = m.group(1) if m else "void"
out = ["// generated: runtime externs + main real signature",
       f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" --fn-size-error "${FN_SIZE:-5000}" build-asm \
    "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" \
    2> "$EVIDENCE/runtime_${rkey}.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -5 "$EVIDENCE/runtime_${rkey}.err"; exit 1; }
fi
step "build-asm --object"
SA_NO_INLINE=1 timeout "${BUILD_TIMEOUT:-3600}" "$SA" \
  --fn-size-error "${FN_SIZE:-5000}" \
  build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" \
  2> "$EVIDENCE/build.err" \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" \
  && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
rm -rf /tmp/swcwd
mkdir -p /tmp/swcwd/CWD
(cd /tmp/swcwd/CWD && ulimit -s unlimited; \
   timeout "${RUN_TIMEOUT:-120}" "$WORK/unit.bin" \
   > "$EVIDENCE/sla.txt" 2> "$EVIDENCE/run.err") \
  || { echo "RUN FAILED"; tail -5 "$EVIDENCE/run.err"; exit 1; }
if diff -u "$EVIDENCE/ocaml.txt" "$EVIDENCE/sla.txt" > "$EVIDENCE/diff.txt"; then
  echo "PASS object-mode differential: $(wc -l < "$EVIDENCE/ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/verdict.txt"
else
  echo "FAIL object-mode differential" | tee "$EVIDENCE/verdict.txt"
  head -60 "$EVIDENCE/diff.txt"; exit 1
fi
step "done"
