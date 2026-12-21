#!/usr/bin/env bash
# context_usage whole+object differential.
#
# Oracle: lib/context_usage.ml extracted verbatim from git
# e5af7620 (181 baseline), compiled with
# tests/context_usage_oracle.ml (ocamlopt, OCaml 4.14.1), run
# TWICE on fresh identical fixture trees, byte-identical
# required. Deps: s14pre Message/Models_catalog/Tui_util stubs (real shapes/verbatim cache_hit_percent @e5af7620) + lib/json.ml verbatim for the Models_catalog stub.
# SLA: tests/context_usage_harness.sla mirrors the oracle rows;
# dump-sa -> bear build-asm whole route and --object +
# runtime route, each on its own fresh fixture tree.
# fn-size peak < 5000 and SA_HEAP_BYTES=1900000000 on
# every route.
#
# Env overrides: TEST_SLA, SA, OCAMLOPT, EVIDENCE, SA_STD_PATH.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/context_usage"
SIBLING="$(dirname "$REPO_ROOT")"
TEST_SLA="${TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$SIBLING/bear-sa/_build/default/bin/main.exe}"
OCAMLOPT="${OCAMLOPT:-$(command -v ocamlopt || true)}"
if [ -z "$OCAMLOPT" ] && [ -x "$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt" ]; then
  OCAMLOPT="$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt"
  export OCAMLLIB="${OCAMLLIB:-$SIBLING/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
  export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
fi
EVIDENCE="${EVIDENCE:-$SIBLING/ae11-evidence-s14-3-context_usage}"
REV="${CONTEXT_USAGE_REV:-e5af76204ac321e545ba905b472d30f57ea6de2b}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-268435456}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then
  export SA_STD_PATH="$SIBLING/sci-std"
fi
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
fail() { echo "FAIL context_usage differential: $1" | tee "$EVIDENCE/verdict.txt"; exit 1; }

run_case() { # $1=fixture root  $2=output file  rest=command
  local root="$1" out="$2"; shift 2
  mkdir -p "$root/home"
  (env -i PATH="$PATH" TZ=Asia/Shanghai \
     HOME="$root/home" FIXDIR="$root"  \
     timeout 120 "$@") > "$out" 2> "$out.err" \
    || { tail -5 "$out.err"; fail "run $out"; }
}

# ---- oracle: verbatim extract, compile, double run ----
step "extract oracle @${REV:0:8}"
mkdir -p "$WORK/oracle-src"
git -C "$REPO_ROOT" show "$REV:lib/json.ml" > "$WORK/oracle-src/json.ml" \
  || fail "git extract json"
git -C "$REPO_ROOT" show "$REV:lib/context_usage.ml" > "$WORK/oracle-src/context_usage.ml" \
  || fail "git extract context_usage"
cp "$REPO_ROOT/sla/assembly/ae11_s14pre_oracle/stubs/message.ml" \
   "$WORK/oracle-src/" || fail "copy stub message.ml"
cp "$REPO_ROOT/sla/assembly/ae11_s14pre_oracle/stubs/models_catalog.ml" \
   "$WORK/oracle-src/" || fail "copy stub models_catalog.ml"
cp "$REPO_ROOT/sla/assembly/ae11_s14pre_oracle/stubs/tui_util.ml" \
   "$WORK/oracle-src/" || fail "copy stub tui_util.ml"
cp "$CRATE/tests/context_usage_oracle.ml" "$WORK/oracle-src/" \
  || fail "copy oracle"
step "build oracle"
(cd "$WORK/oracle-src" && timeout 300 "$OCAMLOPT" -thread \
  -o oracle unix.cmxa threads.cmxa json.ml message.ml models_catalog.ml tui_util.ml context_usage.ml context_usage_oracle.ml) \
  > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { tail -20 "$EVIDENCE/oracle_build.log"; fail "oracle build"; }
run_case "$WORK/fix-oracle1" "$EVIDENCE/oracle_run1.txt" "$WORK/oracle-src/oracle"
run_case "$WORK/fix-oracle2" "$EVIDENCE/oracle_run2.txt" "$WORK/oracle-src/oracle"
cmp -s "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/oracle_run2.txt" \
  || fail "oracle double-run not byte-identical"
step "oracle lines: $(wc -l < "$EVIDENCE/oracle_run1.txt") (double-run identical)"
# ---- SLA harness: dump-sa + fn-size peak ----
step "dump-sa"
(cd "$REPO_ROOT" && timeout 300 "$TEST_SLA" --dump-sa \
  "$CRATE/tests/context_usage_harness.sla") > "$WORK/unit.sa" \
  2> "$EVIDENCE/dump.err" \
  || { tail -5 "$EVIDENCE/dump.err"; fail "dump-sa"; }
python3 - "$WORK/unit.sa" "$EVIDENCE/fn_size.txt" <<'PYEOF' \
  || fail "fn-size peak >= 5000"
import re, sys
peak, peak_fn, cur, cnt = 0, "", None, 0
for line in open(sys.argv[1]).read().splitlines():
    m = re.match(r"@([A-Za-z_][\w]*)\(", line)
    if m and line.rstrip().endswith(":"):
        if cur is not None and cnt > peak:
            peak, peak_fn = cnt, cur
        cur, cnt = m.group(1), 0
    elif cur is not None and line.strip():
        cnt += 1
if cur is not None and cnt > peak:
    peak, peak_fn = cnt, cur
open(sys.argv[2], "w").write(f"fn-size peak {peak} ({peak_fn})\n")
print(f"fn-size peak {peak} ({peak_fn})")
sys.exit(0 if peak < 5000 else 1)
PYEOF

heap_patch() {
  python3 - "$1" <<'PYEOF'
import re, sys
s = open(sys.argv[1]).read()
s = re.sub(r"SA_HEAP_BYTES,\s*\d+", "SA_HEAP_BYTES, 1900000000", s)
open(sys.argv[1], "w").write(s)
PYEOF
}

# ---- whole route ----
step "build-asm whole"
timeout 300 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit.s" \
  > "$EVIDENCE/build_whole.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_whole.log"; fail "build whole"; }
heap_patch "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" \
  || fail "link whole"
run_case "$WORK/fix-sla-whole" "$EVIDENCE/sla_whole.txt" "$WORK/unit.bin"

# ---- object route ----
step "build-asm object"
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
sig = "i64"
for line in lines:
    m = re.match(r"@(?:fn )?main\(\) -> (\S+?):?$", line)
    if m:
        sig = m.group(1)
externs, seen = [], set()
for line in lines:
    if line.startswith("@extern "):
        name = line.split("(")[0]
        if name not in seen:
            seen.add(name)
            externs.append(line)
open(sys.argv[2], "w").write(
    "// generated: runtime externs + main real signature\n"
    f"@extern main() -> {sig}\n" + "\n".join(externs) + "\n")
PYEOF
timeout 300 "$SA" build-asm --fn-size-error 20000 "$WORK/runtime.sa" \
  --runtime -o "$WORK/runtime.s" > "$EVIDENCE/build_runtime.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_runtime.log"; fail "build runtime"; }
heap_patch "$WORK/runtime.s"
as -o "$WORK/runtime.o" "$WORK/runtime.s" || fail "as runtime"
timeout 300 "$SA" build-asm --fn-size-error 20000 "$WORK/unit.sa" \
  --object -o "$WORK/unit_object.s" > "$EVIDENCE/build_object.log" 2>&1 \
  || { tail -8 "$EVIDENCE/build_object.log"; fail "build object"; }
heap_patch "$WORK/unit_object.s"
as -o "$WORK/unit_object.o" "$WORK/unit_object.s" \
  && ld -o "$WORK/unit_object.bin" "$WORK/unit_object.o" "$WORK/runtime.o" \
  || fail "link object"
run_case "$WORK/fix-sla-object" "$EVIDENCE/sla_object.txt" \
  "$WORK/unit_object.bin"

# ---- verdict ----
ok=1
for side in sla_whole sla_object; do
  if ! diff -u "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/$side.txt" \
       > "$EVIDENCE/diff_$side.txt"; then
    ok=0
    echo "MISMATCH $side:"; head -60 "$EVIDENCE/diff_$side.txt"
  fi
done
lines=$(wc -l < "$EVIDENCE/oracle_run1.txt")
if [ "$ok" = 1 ]; then
  echo "PASS context_usage whole+object differential: $lines lines, 0 diff, $(cat "$EVIDENCE/fn_size.txt" | tr -d '\n'), heap SA_HEAP_BYTES=1900000000" \
    | tee "$EVIDENCE/verdict.txt"
else
  fail "output mismatch (see diff_*.txt)"
fi
step "done"

