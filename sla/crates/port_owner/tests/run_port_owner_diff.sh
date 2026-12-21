#!/usr/bin/env bash
# port_owner whole+object differential.
#
# Oracle: lib/port_owner.ml extracted verbatim from git
# e5af7620 (181 baseline), compiled with
# tests/port_owner_oracle.ml (ocamlopt, OCaml 4.14.1), run
# TWICE on fresh identical fixture trees, byte-identical
# required. The fixture puts fake lsof / ps / producer
# scripts on PATH so the original describe / run_capture
# run for real (scripted outputs and exit codes, argv
# logged). SLA: tests/port_owner_harness.sla mirrors the
# oracle rows with the same scripts injected into PowHost;
# dump-sa -> bear build-asm whole route and --object +
# runtime route, each on its own fresh fixture tree.
# fn-size peak < 5000 and SA_HEAP_BYTES=1900000000 on
# every route.
#
# Env overrides: TEST_SLA, SA, OCAMLOPT, EVIDENCE, SA_STD_PATH.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/port_owner"
SIBLING="$(dirname "$REPO_ROOT")"
TEST_SLA="${TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$SIBLING/bear-sa/_build/default/bin/main.exe}"
OCAMLOPT="${OCAMLOPT:-$(command -v ocamlopt || true)}"
if [ -z "$OCAMLOPT" ] && [ -x "$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt" ]; then
  OCAMLOPT="$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt"
  export OCAMLLIB="${OCAMLLIB:-$SIBLING/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
  export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
fi
EVIDENCE="${EVIDENCE:-$SIBLING/ae11-evidence-s14-2-port_owner}"
REV="${PORT_OWNER_REV:-e5af76204ac321e545ba905b472d30f57ea6de2b}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-268435456}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then
  export SA_STD_PATH="$SIBLING/sci-std"
fi
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
fail() { echo "FAIL port_owner differential: $1" | tee "$EVIDENCE/verdict.txt"; exit 1; }

# ---- fixture builder (fake lsof/ps/producer on PATH) ----
cat > "$WORK/fixture.py" <<'PYEOF'
import os, stat, sys

SCRIPT = '''#!/usr/bin/env python3
import os, sys
name = os.path.basename(sys.argv[0])
fix = os.environ["PO_FIX"]
with open(os.path.join(fix, "calls.log"), "a") as f:
    f.write(" ".join([name] + sys.argv[1:]) + "\\n")
if name == "producer" and os.environ.get("PO_PRODUCER_MODE") == "sigpipe":
    sys.stdout.write("a" * 2000000)
    sys.stdout.flush()
    sys.exit(0)
with open(os.path.join(fix, name + "_out"), "rb") as f:
    data = f.read()
try:
    os.write(1, data)
except BrokenPipeError:
    pass
with open(os.path.join(fix, name + "_exit")) as f:
    sys.exit(int(f.read().strip() or "0"))
'''

def build(root):
    os.makedirs(f"{root}/bin", exist_ok=True)
    for name in ("lsof", "ps", "producer"):
        path = f"{root}/bin/{name}"
        with open(path, "w") as f:
            f.write(SCRIPT)
        os.chmod(path, 0o755)
    open(f"{root}/calls.log", "w").close()

build(sys.argv[1])
PYEOF

run_case() { # $1=fixture root  $2=output file  rest=command
  local root="$1" out="$2"; shift 2
  python3 "$WORK/fixture.py" "$root" || fail "fixture build $root"
  (cd "$root" && env -i PATH="$root/bin:$PATH" TZ=Asia/Shanghai \
     HOME="$root" FIXDIR="$root" \
     timeout 120 "$@") > "$out" 2> "$out.err" \
    || { tail -5 "$out.err"; fail "run $out"; }
}

# ---- oracle: verbatim extract, compile, double run ----
step "extract oracle @${REV:0:8}"
git -C "$REPO_ROOT" show "$REV:lib/port_owner.ml" > "$WORK/port_owner.ml" \
  || fail "git extract port_owner"
cp "$CRATE/tests/port_owner_oracle.ml" "$WORK/"
step "build oracle"
timeout 300 "$OCAMLOPT" -thread -I "$WORK" -o "$WORK/oracle" \
  unix.cmxa threads.cmxa "$WORK/port_owner.ml" \
  "$WORK/port_owner_oracle.ml" > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { tail -20 "$EVIDENCE/oracle_build.log"; fail "oracle build"; }
run_case "$WORK/fix-oracle1" "$EVIDENCE/oracle_run1.txt" "$WORK/oracle"
run_case "$WORK/fix-oracle2" "$EVIDENCE/oracle_run2.txt" "$WORK/oracle"
cmp -s "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/oracle_run2.txt" \
  || fail "oracle double-run not byte-identical"
step "oracle lines: $(wc -l < "$EVIDENCE/oracle_run1.txt") (double-run identical)"

# ---- SLA harness: dump-sa + fn-size peak ----
step "dump-sa"
(cd "$REPO_ROOT" && timeout 300 "$TEST_SLA" --dump-sa \
  "$CRATE/tests/port_owner_harness.sla") > "$WORK/unit.sa" \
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
  echo "PASS port_owner whole+object differential: $lines lines, 0 diff, $(cat "$EVIDENCE/fn_size.txt" | tr -d '\n'), heap SA_HEAP_BYTES=1900000000" \
    | tee "$EVIDENCE/verdict.txt"
else
  fail "output mismatch (see diff_*.txt)"
fi
step "done"
