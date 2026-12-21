#!/usr/bin/env bash
# gc_policy whole+object differential.
#
# Oracle: gc_policy extracted verbatim from git e5af7620
# (181 baseline), compiled with tests/gc_policy_oracle.ml
# (ocamlopt, OCaml 4.14.1), run TWICE on fresh identical
# fixture trees, byte-identical required. SLA:
# tests/gc_policy_harness.sla mirrors the oracle rows; dump-sa ->
# bear build-asm whole route and --object + runtime route,
# each on its own fresh fixture tree. fn-size peak < 5000
# and SA_HEAP_BYTES=1900000000 on every route.
#
# Env overrides: TEST_SLA, SA, OCAMLOPT, EVIDENCE, SA_STD_PATH.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/gc_policy"
SIBLING="$(dirname "$REPO_ROOT")"
TEST_SLA="${TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$SIBLING/bear-sa/_build/default/bin/main.exe}"
OCAMLOPT="${OCAMLOPT:-$(command -v ocamlopt || true)}"
if [ -z "$OCAMLOPT" ] && [ -x "$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt" ]; then
  OCAMLOPT="$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt"
  export OCAMLLIB="${OCAMLLIB:-$SIBLING/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
  export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
fi
EVIDENCE="${EVIDENCE:-$SIBLING/ae11-evidence-s14-3-gc_policy}"
REV="${GC_POLICY_REV:-e5af76204ac321e545ba905b472d30f57ea6de2b}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-268435456}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then
  export SA_STD_PATH="$SIBLING/sci-std"
fi
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
fail() { echo "FAIL gc_policy differential: $1" | tee "$EVIDENCE/verdict.txt"; exit 1; }

# Scenario driver: each scenario runs the binary once with
# real argv/env (oracle) or the mirrored injected surface
# (SLA: GCP_ARGV, GCP_MEMINFO = real /proc/meminfo content).
cat > "$WORK/driver.py" <<'PYEOF'
import os, subprocess, sys

kind, binary, fixroot, outfile = sys.argv[1:5]
meminfo = open("/proc/meminfo").read()

# (name, deep, env, argv)  {FIX} = per-scenario fixture dir
SCEN = [
    ("main_mem64", "main",
     {"OPENCODE_MEM": "64",
      "OPENCODE_DEBUG_TIMING": "{FIX}/trace.log"}, []),
    ("full_low0", "full",
     {"OPENCODE_LOW_MEM": "0",
      "OPENCODE_DEBUG_TIMING": "{FIX}/trace.log"}, []),
    ("t32_trace_unwritable", "t32",
     {"OPENCODE_MEM": "32",
      "OPENCODE_DEBUG_TIMING": "{FIX}/nope/trace.log"}, []),
    ("t16_no_trace", "t16", {"OPENCODE_MEM": "16"}, []),
    ("t128_trace", "t128",
     {"OPENCODE_MEM": "128",
      "OPENCODE_DEBUG_TIMING": "{FIX}/trace.log"}, []),
    ("argv_mem32_env64", "", {"OPENCODE_MEM": "64"},
     ["--mem", "32"]),
    ("argv_mem_eq16", "", {}, ["--mem=16"]),
    ("argv_dashdash", "", {"OPENCODE_LOW_MEM": "0"},
     ["--", "--mem", "32"]),
    ("argv_mem_bad_env96", "", {"OPENCODE_MEM": "96"},
     ["--mem", "abc"]),
    ("argv_mem_trailing_low1", "", {"OPENCODE_LOW_MEM": "1"},
     ["--mem"]),
    ("argv_mem0_low2", "", {"OPENCODE_LOW_MEM": "2"},
     ["--mem=0"]),
    ("argv_mem_mid", "", {}, ["x", "--mem", "48", "y"]),
    ("argv_memx_lowoff", "", {"OPENCODE_LOW_MEM": "off"},
     ["--memx", "32"]),
    ("argv_mem_empty_env200", "", {"OPENCODE_MEM": "200"},
     ["--mem="]),
]
for v in ["1024", "1023", "96", "95", "48", "47", "24", "23",
          "1", " 64m ", "64M", "0", "-5", "abc", "", "0x40",
          "1_000"]:
    SCEN.append((f"env_mem_{v!r}", "", {"OPENCODE_MEM": v}, []))
for v in ["1", "true", "yes", "on", "2", "0", "false", "no",
          "off", "TRUE", "", "3"]:
    SCEN.append((f"env_low_{v!r}", "",
                 {"OPENCODE_LOW_MEM": v}, []))
SCEN.append(("env_none_meminfo", "", {}, []))
SCEN.append(("env_mem64_low0", "",
             {"OPENCODE_MEM": "64", "OPENCODE_LOW_MEM": "0"}, []))

out = []
for name, deep, env, argv in SCEN:
    fix = os.path.join(fixroot, name.replace("/", "_"))
    os.makedirs(fix + "/home", exist_ok=True)
    e = {"PATH": os.environ["PATH"], "TZ": "Asia/Shanghai",
         "HOME": fix + "/home", "FIXDIR": fix,
         "GCP_DEEP": deep, "GCP_STUB_LOG": fix + "/stub.log"}
    for k, v in env.items():
        e[k] = v.replace("{FIX}", fix)
    if kind == "sla":
        e["GCP_ARGV"] = "|".join(argv)
        e["GCP_MEMINFO"] = meminfo
        if deep == "t32":
            e["GCP_TRACE_FAILS"] = "1"
        cmd = [binary]
    else:
        cmd = [binary] + argv
    r = subprocess.run(cmd, env=e, cwd=fix, timeout=120,
                       capture_output=True)
    if r.returncode != 0:
        sys.stderr.write(f"scenario {name} rc={r.returncode}\n")
        sys.stderr.write(r.stderr.decode(errors="replace")[-2000:])
        sys.exit(1)
    out.append(f"== {name}\n".encode() + r.stdout)
open(outfile, "wb").write(b"".join(out))
PYEOF

run_case() { # $1=fixture root  $2=output file  $3=kind  $4=binary
  mkdir -p "$1"
  timeout 600 python3 "$WORK/driver.py" "$3" "$4" "$1" "$2" \
    2> "$2.err" || { tail -5 "$2.err"; fail "run $2"; }
}

# ---- oracle: verbatim extract, compile, double run ----
step "extract oracle @${REV:0:8}"
for m in gc_policy; do
  git -C "$REPO_ROOT" show "$REV:lib/$m.ml" > "$WORK/$m.ml" \
    || fail "git extract $m"
done
cp "$CRATE/tests/gc_policy_oracle.ml" "$WORK/"
# Inert malloc stubs (shape of sla/assembly/ae11_s14pre_oracle/
# stubs/gc_policy_stubs.c: false/0), extended to log calls to
# $GCP_STUB_LOG so tune/trim are observable.
cat > "$WORK/gc_policy_stubs.c" <<'CEOF'
#include <caml/mlvalues.h>
#include <stdio.h>
#include <stdlib.h>

static void stub_log(const char *line) {
  const char *path = getenv("GCP_STUB_LOG");
  if (!path) return;
  FILE *f = fopen(path, "a");
  if (!f) return;
  fputs(line, f);
  fclose(f);
}

CAMLprim value ocaml_opencode_malloc_tune(value a, value b) {
  char buf[64];
  snprintf(buf, sizeof buf, "tune %ld %ld\n", Long_val(a),
           Long_val(b));
  stub_log(buf);
  return Val_false;
}

CAMLprim value ocaml_opencode_malloc_trim(value unit) {
  (void)unit;
  stub_log("trim\n");
  return Val_false;
}

CAMLprim value ocaml_opencode_trim_file_text(value unit) {
  (void)unit;
  stub_log("trim_text\n");
  return Val_int(0);
}

CAMLprim value ocaml_opencode_trim_file_data(value unit) {
  (void)unit;
  stub_log("trim_data\n");
  return Val_int(0);
}
CEOF
step "build oracle"
timeout 300 "$OCAMLOPT" -thread -I "$WORK" -o "$WORK/oracle" \
  unix.cmxa threads.cmxa "$WORK/gc_policy_stubs.c" \
  "$WORK/gc_policy.ml" \
  "$WORK/gc_policy_oracle.ml" > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { tail -20 "$EVIDENCE/oracle_build.log"; fail "oracle build"; }
run_case "$WORK/fix-oracle1" "$EVIDENCE/oracle_run1.txt" oracle "$WORK/oracle"
run_case "$WORK/fix-oracle2" "$EVIDENCE/oracle_run2.txt" oracle "$WORK/oracle"
cmp -s "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/oracle_run2.txt" \
  || fail "oracle double-run not byte-identical"
step "oracle lines: $(wc -l < "$EVIDENCE/oracle_run1.txt") (double-run identical)"

# ---- SLA harness: dump-sa + fn-size peak ----
step "dump-sa"
(cd "$REPO_ROOT" && timeout 300 "$TEST_SLA" --dump-sa \
  "$CRATE/tests/gc_policy_harness.sla") > "$WORK/unit.sa" \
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
run_case "$WORK/fix-sla-whole" "$EVIDENCE/sla_whole.txt" sla "$WORK/unit.bin"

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
run_case "$WORK/fix-sla-object" "$EVIDENCE/sla_object.txt" sla "$WORK/unit_object.bin"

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
  echo "PASS gc_policy whole+object differential: $lines lines, 0 diff, $(cat "$EVIDENCE/fn_size.txt" | tr -d '\n'), heap SA_HEAP_BYTES=1900000000" \
    | tee "$EVIDENCE/verdict.txt"
else
  fail "output mismatch (see diff_*.txt)"
fi
step "done"
