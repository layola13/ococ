#!/usr/bin/env bash
# Differential run: OCaml original (lib/shell_cleanup.ml) vs
# SLA port, each on an identical data tree.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$HOME/workspace/toolchain/root/usr/lib/ocaml/stublibs}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence-g}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# native leg (xiaomao ruling 85891): dump-sa -> build-asm -> as/ld -> run;
# exit code is the native process code. No interp leg anywhere.
NATIVE_SEQ=0
native_run() {
  # usage: native_run <harness> <stdout> <stderr> [VAR=value ...]
  local harness="$1" out="$2" err="$3"; shift 3
  NATIVE_SEQ=$((NATIVE_SEQ+1))
  local base="$WORK/native_$NATIVE_SEQ"
  timeout 300 "${SLA_TEST_SLA:-${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}}" --dump-sa "$harness" > "$base.sa" 2> "$err.dump" || { echo "DUMP FAILED $harness"; tail -5 "$err.dump"; return 1; }
  (ulimit -s unlimited; SA_NO_INLINE=1 SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci_local}" timeout 900 "${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}" --fn-size-error "${FN_SIZE:-5000}" build-asm "$base.sa" -o "$base.s") > "$err.buildasm" 2>&1 || { echo "BUILD-ASM FAILED $harness"; tail -5 "$err.buildasm"; return 1; }
  timeout 300 as "$base.s" -o "$base.o" 2> "$err.as" || { echo "AS FAILED $harness"; tail -5 "$err.as"; return 1; }
  timeout 120 ld "$base.o" -o "$base" -lc -lm -lpthread --dynamic-linker /lib64/ld-linux-x86-64.so.2 2> "$err.ld" || { echo "LD FAILED $harness"; tail -5 "$err.ld"; return 1; }
  env "$@" timeout 300 "$base" > "$out" 2> "$err"
}

cp lib/shell_cleanup.ml sla/crates/shell_cleanup/tests/shell_cleanup_oracle.ml "$WORK/"
"$OCAMLC" -I "$WORK" -o "$WORK/oracle" unix.cma "$WORK/shell_cleanup.ml" "$WORK/shell_cleanup_oracle.ml"

for side in ocaml sla; do
  mkdir -p "$WORK/data-$side/shell/proj1" "$WORK/data-$side/shell/proj2"
done
"$HOME/workspace/toolchain/root/usr/bin/ocamlrun" "$WORK/oracle" "$WORK/data-ocaml" > "$EVIDENCE/shell_cleanup_ocaml.txt"

# Build the SLA-side tree with the same files/mtimes the
# oracle creates (now = 1700000000).
python3 - "$WORK/data-sla" <<'PY'
import os, sys
base = sys.argv[1]
now = 1700000000.0
day = 86400.0
files = [
    ("shell/proj1/sh_aaaaaaaaaaaa.out", 10.0),
    ("shell/proj1/sh_bbbbbbbbbbbb.out", 1.0),
    ("shell/proj1/sh_cccccccccccc.out", 10.0),
    ("shell/proj1/notes.txt", 30.0),
    ("shell/proj1/sh_dddddddddddd.out", 7.0),
    ("shell/proj2/sh_eeeeeeeeeeee.out", 8.0),
    ("shell/proj2/sh_ffffffffffff.out", 6.0),
    ("shell/sh_999999999999.out", 30.0),
]
for rel, age in files:
    p = os.path.join(base, rel)
    with open(p, "w") as f:
        f.write("x")
    t = now - age * day
    os.utime(p, (t, t))
PY

sed "s|__DATA__|$WORK/data-sla|" sla/crates/shell_cleanup/tests/shell_cleanup_harness.sla > "$WORK/harness.sla"
sed -i 's|@import "../src/shell_cleanup.sla"|@import "'"$PWD"'/sla/crates/shell_cleanup/src/shell_cleanup.sla"|' "$WORK/harness.sla"
native_run "$WORK/harness.sla" "$EVIDENCE/shell_cleanup_sla_raw.txt" "$EVIDENCE/shell_cleanup_sla_stderr.txt"
cat "$EVIDENCE/shell_cleanup_sla_raw.txt" > "$EVIDENCE/shell_cleanup_sla.txt"

if diff -u "$EVIDENCE/shell_cleanup_ocaml.txt" "$EVIDENCE/shell_cleanup_sla.txt" > "$EVIDENCE/shell_cleanup_diff.txt"; then
  echo "shell_cleanup differential: PASS ($(wc -l < "$EVIDENCE/shell_cleanup_ocaml.txt") canonical lines, 0 diff)"
else
  echo "shell_cleanup differential: FAIL"
  cat "$EVIDENCE/shell_cleanup_diff.txt"
  exit 1
fi
