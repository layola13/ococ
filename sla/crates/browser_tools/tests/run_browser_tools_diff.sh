#!/usr/bin/env bash
# browser_tools differential: original lib/browser_tools.ml at
# e5af7620 (verbatim from git, real json/global_paths/message/
# browser_connection/browser_rpc + PRE oracle permission/
# provider_bedrock stubs) vs the SLA crate, whole + object.
# Heap 1900000000, fn-size peak < 5000.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/browser_tools"
EVIDENCE="${EVIDENCE:-$HOME/workspace/ae11-evidence-s14-1-browser_tools}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/bear-sa/_build/default/bin/main.exe}"
HOME_TC="$HOME/workspace/toolchain-ocaml-4.14.1/root/usr"
OCAMLOPT="${OCAMLOPT:-$HOME_TC/bin/ocamlopt}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci-corpus}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-268435456}"
REV="${REV:-e5af7620}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
fail() { echo "FAILED: $1"; exit 1; }

make_fixture() {
  local root="$1"
  mkdir -p "$root/ws/sub" "$root/ws/dir1" "$root/home"
  printf '<h1>hi</h1>' > "$root/ws/report.html"
  printf 'hello upload' > "$root/ws/note.txt"
  printf 'inner' > "$root/ws/sub/inner.txt"
  printf 'outside' > "$root/outside.txt"
  python3 -c "import sys; open(sys.argv[1],'wb').write(bytes([137,80,78,71,13,10,26,10])+b'browser-tools-pic')" "$root/ws/pic.png"
  ln -s note.txt "$root/ws/link.txt"
  ln -s ../outside.txt "$root/ws/escape.txt"
  truncate -s 5242881 "$root/ws/big.bin"
}
run_env() {
  local root="$1"; shift
  FIXDIR="$root" HOME="$root/home" \
  XDG_CACHE_HOME="$root/home/.cache" \
  XDG_CONFIG_HOME="$root/home/.config" \
  XDG_DATA_HOME="$root/home/.local/share" \
  XDG_STATE_HOME="$root/home/.local/state" \
  timeout 120 "$@"
}

step "extract oracle sources at $REV"
mkdir -p "$WORK/oracle-src"
for m in json global_paths message browser_connection browser_rpc browser_tools; do
  git -C "$REPO_ROOT" show "$REV:lib/$m.ml" > "$WORK/oracle-src/$m.ml" \
    || fail "extract $m"
done
cp "$REPO_ROOT/sla/assembly/ae11_s14pre_oracle/stubs/permission.ml" \
   "$REPO_ROOT/sla/assembly/ae11_s14pre_oracle/stubs/provider_bedrock.ml" \
   "$WORK/oracle-src/" || fail "copy stubs"
cp "$CRATE/tests/browser_tools_oracle.ml" "$WORK/oracle-src/" || fail "copy oracle"
step "compile oracle"
(cd "$WORK/oracle-src" && timeout 300 "$OCAMLOPT" -thread -o oracle \
  unix.cmxa threads.cmxa json.ml global_paths.ml message.ml \
  permission.ml provider_bedrock.ml browser_connection.ml \
  browser_rpc.ml browser_tools.ml browser_tools_oracle.ml) \
  > "$EVIDENCE/oracle-compile.log" 2>&1 \
  || { tail -20 "$EVIDENCE/oracle-compile.log"; fail "oracle compile"; }
for i in 1 2; do
  make_fixture "$WORK/fix-oracle$i"
  run_env "$WORK/fix-oracle$i" "$WORK/oracle-src/oracle" \
    > "$EVIDENCE/oracle-run$i.txt" 2> "$EVIDENCE/oracle-run$i.err" \
    || { tail -5 "$EVIDENCE/oracle-run$i.err"; fail "oracle run $i"; }
done
cmp -s "$EVIDENCE/oracle-run1.txt" "$EVIDENCE/oracle-run2.txt" \
  || fail "oracle double-run differs"
LINES=$(wc -l < "$EVIDENCE/oracle-run1.txt")
step "oracle double-run byte-identical: $LINES lines"

step "dump-sa harness"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/browser_tools_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { tail -20 "$EVIDENCE/dump.err"; fail "dump-sa"; }
python3 - "$WORK/unit.sa" "$EVIDENCE/fn_size.txt" <<'PYEOF' || fail "fn-size"
import re, sys
peak, peak_fn, cur, cnt = 0, '', None, 0
for line in open(sys.argv[1]).read().splitlines():
    m = re.match(r'@([A-Za-z_][\w]*)\(', line)
    if m and line.rstrip().endswith(':'):
        if cur is not None and cnt > peak:
            peak, peak_fn = cnt, cur
        cur, cnt = m.group(1), 0
    elif cur is not None and line.strip():
        cnt += 1
if cur is not None and cnt > peak:
    peak, peak_fn = cnt, cur
open(sys.argv[2], 'w').write(f'fn-size peak {peak} ({peak_fn})\n')
print(f'fn-size peak {peak} ({peak_fn})')
sys.exit(0 if peak < 5000 else 1)
PYEOF
heap_patch() {
  python3 - "$1" <<'PYEOF'
import re, sys
s = open(sys.argv[1]).read()
s2 = re.sub(r'SA_HEAP_BYTES,\s*\d+', 'SA_HEAP_BYTES, 1900000000', s)
open(sys.argv[1], 'w').write(s2)
PYEOF
}

step "build-asm whole"
timeout 600 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit.s" \
  > "$EVIDENCE/build-whole.log" 2>&1 \
  || { tail -20 "$EVIDENCE/build-whole.log"; fail "build whole"; }
heap_patch "$WORK/unit.s"
grep -q "SA_HEAP_BYTES, 1900000000" "$WORK/unit.s" || fail "heap whole"
as -o "$WORK/unit.o" "$WORK/unit.s" || fail "as whole"
ld -o "$WORK/unit.bin" "$WORK/unit.o" || fail "ld whole"
make_fixture "$WORK/fix-whole"
(ulimit -s unlimited; run_env "$WORK/fix-whole" "$WORK/unit.bin") \
  > "$EVIDENCE/sla-whole.txt" 2> "$EVIDENCE/sla-whole.err" \
  || { tail -5 "$EVIDENCE/sla-whole.err"; fail "run whole"; }
step "whole lines: $(wc -l < "$EVIDENCE/sla-whole.txt")"

step "build-asm object"
python3 - "$WORK/unit.sa" "$WORK/runtime.sa" <<'PYEOF'
import re, sys
lines = open(sys.argv[1]).read().splitlines()
sig = 'i64'
for line in lines:
    m = re.match(r'@(?:fn )?main\(\) -> (\S+):?', line)
    if m:
        sig = m.group(1)
externs, seen = [], set()
for line in lines:
    if line.startswith('@extern '):
        name = line.split('(')[0]
        if name not in seen:
            seen.add(name)
            externs.append(line)
open(sys.argv[2], 'w').write(
    '// generated: runtime externs + main real signature\n'
    f'@extern main() -> {sig}\n' + '\n'.join(externs) + '\n')
PYEOF
timeout 600 "$SA" build-asm --fn-size-error 20000 "$WORK/runtime.sa" \
  --runtime -o "$WORK/runtime.s" > "$EVIDENCE/build-runtime.log" 2>&1 \
  || { tail -20 "$EVIDENCE/build-runtime.log"; fail "build runtime"; }
heap_patch "$WORK/runtime.s"
as -o "$WORK/runtime.o" "$WORK/runtime.s" || fail "as runtime"
timeout 600 "$SA" build-asm --fn-size-error 20000 "$WORK/unit.sa" \
  --object -o "$WORK/unit_object.s" > "$EVIDENCE/build-object.log" 2>&1 \
  || { tail -20 "$EVIDENCE/build-object.log"; fail "build object"; }
heap_patch "$WORK/unit_object.s"
as -o "$WORK/unit_object.o" "$WORK/unit_object.s" || fail "as object"
ld -o "$WORK/unit_object.bin" "$WORK/unit_object.o" "$WORK/runtime.o" \
  || fail "ld object"
make_fixture "$WORK/fix-object"
(ulimit -s unlimited; run_env "$WORK/fix-object" "$WORK/unit_object.bin") \
  > "$EVIDENCE/sla-object.txt" 2> "$EVIDENCE/sla-object.err" \
  || { tail -5 "$EVIDENCE/sla-object.err"; fail "run object"; }
step "object lines: $(wc -l < "$EVIDENCE/sla-object.txt")"

ok=1
diff -u "$EVIDENCE/oracle-run1.txt" "$EVIDENCE/sla-whole.txt" \
  > "$EVIDENCE/diff-whole.txt" || ok=0
diff -u "$EVIDENCE/oracle-run1.txt" "$EVIDENCE/sla-object.txt" \
  > "$EVIDENCE/diff-object.txt" || ok=0
PEAK=$(cat "$EVIDENCE/fn_size.txt")
if [ "$ok" = 1 ]; then
  echo "PASS browser_tools differential: $LINES lines, whole+object 0 diff, $PEAK, heap 1900000000" \
    | tee "$EVIDENCE/verdict.txt"
else
  echo "FAIL browser_tools differential: $LINES oracle lines, $PEAK" \
    | tee "$EVIDENCE/verdict.txt"
  head -80 "$EVIDENCE/diff-whole.txt"
  head -80 "$EVIDENCE/diff-object.txt"
  exit 1
fi
step "done"
