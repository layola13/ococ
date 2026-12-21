#!/usr/bin/env bash
# fuzzy_accents differential: OCaml lib/fuzzy_accents.ml fold
# table + fuzzy.ml binary search vs SLA port, native whole
# (dump-sa -> build-asm SA_NO_INLINE=1 -> as/ld), cp sweep
# 0..0x2200 plus specials. Exit 0 iff 0 diff.
# Env: REPO_ROOT, OCAMLC, OCAMLRUN, TEST_SLA, SA, EVIDENCE.
set -u
CRATE="$(cd "$(dirname "$0")/.." && pwd)"
REPO_ROOT="${REPO_ROOT:-$(cd "$CRATE/../../.." && pwd)}"
TC_BIN=""; TC_LIB=""
for cand in "$HOME/workspace/toolchain-ocaml-4.14.1/root/usr" \
            "$HOME/workspace/bear-ocaml/toolchain/tc/usr"; do
  if [ -x "$cand/bin/ocamlc.opt" ] || [ -d "$cand/lib/ocaml" ]; then
    TC_LIB="$cand/lib/ocaml"
    if [ -x "$cand/bin/ocamlc.opt" ]; then TC_BIN="$cand/bin"; fi
    break
  fi
done
if [ -z "$TC_BIN" ] && [ -x "$HOME/workspace/bear-ocaml/toolchain/tcbin/ocamlc.opt" ]; then
  TC_BIN="$HOME/workspace/bear-ocaml/toolchain/tcbin"
fi
OCAMLC="${OCAMLC:-${TC_BIN:+$TC_BIN/ocamlc.opt}}"; OCAMLC="${OCAMLC:-ocamlc}"
OCAMLRUN="${OCAMLRUN:-${TC_BIN:+$TC_BIN/ocamlrun}}"; OCAMLRUN="${OCAMLRUN:-ocamlrun}"
if [ -n "$TC_LIB" ] && [ -d "$TC_LIB" ]; then
  export OCAMLLIB="${OCAMLLIB:-$TC_LIB}"
  export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
fi
TEST_SLA="${TEST_SLA:-$HOME/workspace/bear-ocaml/wt-sla-9406/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/bear-ocaml/ocaml-sci/_build/default/bin/main.exe}"
EVIDENCE="${EVIDENCE:-$(mktemp -d)}"; mkdir -p "$EVIDENCE"
WORK="$(mktemp -d "$EVIDENCE/work.XXXXXX")"
echo "evidence: $EVIDENCE"
cp "$REPO_ROOT/lib/fuzzy_accents.ml" "$CRATE/tests/fuzzy_accents_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -I "$WORK" -o "$WORK/oracle" \
  "$WORK/fuzzy_accents.ml" "$WORK/fuzzy_accents_oracle.ml" \
  > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/oracle_build.log"; exit 1; }
timeout 60 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/ocaml.txt" 2> "$EVIDENCE/oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; exit 1; }
echo "oracle lines: $(wc -l < "$EVIDENCE/ocaml.txt")"
mkdir -p "$WORK/crates"
cp -r "$CRATE" "$WORK/crates/fuzzy_accents"
ln -sfn "$REPO_ROOT/sla/crates/str_util" "$WORK/crates/str_util"
HARNESS="$WORK/crates/fuzzy_accents/tests/fuzzy_accents_harness.sla"
timeout 180 "$TEST_SLA" --dump-sa "$HARNESS" > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP FAILED"; tail -5 "$EVIDENCE/dump.err"; exit 1; }
echo "unit.sa lines: $(wc -l < "$WORK/unit.sa")"
SA_NO_INLINE=1 timeout 900 "$SA" build-asm "$WORK/unit.sa" -o "$WORK/unit.s" \
  > "$EVIDENCE/build.log" 2>&1 \
  || { echo "BUILD FAILED"; tail -8 "$EVIDENCE/build.log"; exit 1; }
sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit.s"
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" \
  || { echo "LINK FAILED"; exit 1; }
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" \
  > "$EVIDENCE/sla_native.txt" 2> "$EVIDENCE/native_run.err") \
  || { echo "NATIVE RUN FAILED"; tail -5 "$EVIDENCE/native_run.err"; exit 1; }
echo "native lines: $(wc -l < "$EVIDENCE/sla_native.txt")"
if diff -u "$EVIDENCE/ocaml.txt" "$EVIDENCE/sla_native.txt" > "$EVIDENCE/diff_native.txt"; then
  echo "PASS fuzzy_accents native whole differential: $(wc -l < "$EVIDENCE/ocaml.txt") lines, 0 diff"
else
  echo "FAIL fuzzy_accents native whole differential"; head -40 "$EVIDENCE/diff_native.txt"; exit 1
fi
