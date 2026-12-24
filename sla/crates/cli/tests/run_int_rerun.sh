#!/usr/bin/env bash
# AE12 integration rerun (Muse DM 91221 caliber): oracle segmented
# assembly to 33054 lines + sha, SLA split two processes 0 diff.
# Union 1474 cases (AE12-S45 1398 + mainline AB7 76 of 78; dropped
# ab7-reload-plain/ab7-api-unknown oracle CRASH, SLA POSTPARSE).
# Oracle full run may hit the long tail: completed cases are kept,
# missing tail cases rerun via --case, the 2 crash cases dropped,
# segments spliced and sha-reported. SLA: dump-sa -> split harness
# calls 0-737 / 738-1473 -> build-asm whole each half,
# SA_HEAP_BYTES=2000000000 (single-process ~case1364 segfault, arena
# offset crosses 2^31; no default-basis PASS claim), chunked
# assembly via split_as.py, run halves as two processes.
# Env overrides: TEST_SLA, SA, SA_STD_PATH, OCAMLRUN, EVIDENCE,
# ORACLE_TIMEOUT (default 2400), SPLIT_AS_LIMIT_MB (default 16).
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
WORK="${EVIDENCE:-$SCRIPT_DIR/.work-int-rerun}"
mkdir -p "$WORK"
SIBLING="$(dirname "$REPO")"
TEST_SLA="${TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$SIBLING/bear-sa/_build/default/bin/main.exe}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then export SA_STD_PATH="$SIBLING/sci-std"; fi
export SA_MAX_SOURCE_BYTES=200000000
export SPLIT_AS_LIMIT_MB="${SPLIT_AS_LIMIT_MB:-16}"
OCAMLRUN="${OCAMLRUN:-$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlrun}"
if [ -d "$SIBLING/toolchain-ocaml-4.14.1/root/usr/lib/ocaml" ]; then
  export OCAMLLIB="${OCAMLLIB:-$SIBLING/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
  export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
fi
t0=$(date +%s); step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "oracle build"
AK2_EV="$WORK" timeout 280 python3 "$SCRIPT_DIR/build_oracle.py" > "$WORK/oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$WORK/oracle_build.log"; exit 1; }

step "oracle full run (segment 1)"
timeout "${ORACLE_TIMEOUT:-2400}" "$OCAMLRUN" "$WORK/oracle-work/oracle" \
  > "$WORK/oracle1.txt" 2> "$WORK/oracle1.err"
echo "oracle full rc=$? lines=$(wc -l < "$WORK/oracle1.txt") cases=$(grep -c '^== ' "$WORK/oracle1.txt")"

step "oracle tail subset + splice"
python3 - "$WORK" "$OCAMLRUN" <<'PY' || { echo "ORACLE SPLICE FAILED"; exit 1; }
import hashlib, subprocess, sys
work, ocamlrun = sys.argv[1], sys.argv[2]
drop = {"ab7-reload-plain", "ab7-api-unknown"}
cases = [l.split()[1] for l in open(f"{work}/oracle_cases.txt")] \
    if False else None
# case order = oracle_cases.ml order via harness case ids in oracle1
done = [l[3:].strip() for l in open(f"{work}/oracle1.txt", errors="replace")
        if l.startswith("== ")]
print(f"oracle segment1 cases={len(done)}")
# tail = last 13 union cases not completed; names fixed by union tail
tail = ["ab7-reload-plain","ab7-reload-conflict","ab7-api-unknown",
        "ab7-api-badmethod","ab7-root-session","ab7-root-nodir",
        "ab7-machine-update-name","ab7-machine-update-all",
        "ab7-machine-update-opts","ab7-machine-update-server",
        "ab7-machine-update-https","ab7-session-list-seeded",
        "ab7-debug-paths-env"]
missing = [c for c in tail if c not in done]
sub = b""
for c in missing:
    r = subprocess.run([ocamlrun, f"{work}/oracle-work/oracle",
                        "--case", c], capture_output=True, timeout=280)
    sub += r.stdout
open(f"{work}/oracle_subset.txt", "wb").write(sub)
keep, cur = [], None
for l in sub.splitlines(keepends=True):
    if l.startswith(b"== "):
        cur = l[3:].strip().decode()
    if cur not in drop:
        keep.append(l)
seg1 = open(f"{work}/oracle1.txt", "rb").read()
kept = b"".join(keep)
open(f"{work}/oracle.txt", "wb").write(seg1 + kept)
for name, data in [("oracle1", seg1), ("oracle_subset_kept", kept),
                   ("oracle", seg1 + kept)]:
    print(name, "lines", data.count(b"\n"),
          "sha256", hashlib.sha256(data).hexdigest())
PY
step "oracle lines: $(wc -l < "$WORK/oracle.txt") cases: $(grep -c '^== ' "$WORK/oracle.txt")"

step "dump-sa + split harness halves"
timeout 120 "$TEST_SLA" --dump-sa "$SCRIPT_DIR/cli_harness.sla" > "$WORK/unit.sa" 2> "$WORK/dump.err" \
  || { echo "DUMP FAILED"; tail -10 "$WORK/dump.err"; exit 1; }
python3 - "$WORK" <<'PY'
import re, sys
work = sys.argv[1]
lines = open(f"{work}/unit.sa").read().splitlines(True)
for name, lo, hi in [("a", 0, 737), ("b", 738, 1475)]:
    out = []
    for l in lines:
        m = re.match(r"    call @h_case_(\d+)\(\)", l)
        if m and not (lo <= int(m.group(1)) <= hi):
            continue
        out.append(l)
    open(f"{work}/unit_{name}.sa", "w").write("".join(out))
print("split sa ok")
PY

for h in a b; do
  step "build-asm whole $h + chunked assembly"
  timeout 280 "$SA" build-asm "$WORK/unit_$h.sa" -o "$WORK/unit_$h.s" 2> "$WORK/build_$h.err" \
    || { echo "BUILD_${h} FAILED"; tail -5 "$WORK/build_$h.err"; exit 1; }
  sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/unit_$h.s"
  timeout 600 python3 "$SCRIPT_DIR/split_as.py" "$WORK/unit_$h.s" "$WORK/unit_$h.bin" \
    > "$WORK/split_$h.log" 2>&1 \
    || { echo "LINK_${h} FAILED"; tail -5 "$WORK/split_$h.log"; exit 1; }
  step "sla run $h (split process)"
  (ulimit -s unlimited; timeout 280 "$WORK/unit_$h.bin" > "$WORK/sla_$h.txt" 2> "$WORK/sla_${h}_err.log") \
    || { echo "SLA_${h} FAILED"; tail -5 "$WORK/sla_${h}_err.log"; exit 1; }
  echo "sla_$h lines=$(wc -l < "$WORK/sla_$h.txt") cases=$(grep -c '^== ' "$WORK/sla_$h.txt")"
  sha256sum "$WORK/sla_$h.txt"
done
cat "$WORK/sla_a.txt" "$WORK/sla_b.txt" > "$WORK/sla.txt"

step "diff + sha"
diff "$WORK/oracle.txt" "$WORK/sla.txt" > "$WORK/diff.txt" \
  && echo "DIFF0" || { echo "DIFF_NONZERO lines=$(wc -l < "$WORK/diff.txt")"; head -20 "$WORK/diff.txt"; exit 1; }
wc -l "$WORK/oracle.txt" "$WORK/sla.txt"
sha256sum "$WORK/oracle.txt" "$WORK/sla.txt"
echo "INT_RERUN_DONE"
