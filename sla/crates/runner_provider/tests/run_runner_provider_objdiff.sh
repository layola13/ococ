#!/usr/bin/env bash
# runner_provider native differential.
# Oracle: real lib/runner_provider.ml + real provider/transport-adjacent
# lib files + verbatim-slice stubs and scripted host surfaces
# (tests/oracle_src/*.ml).
# SLA: dump-sa -> split SA into 12 object parts (the whole-program SA is
# ~11M lines, over SA's 10M expanded-line macro budget) -> SA build-asm
# --object per part + --runtime -> as/ld -> native run. The harness runs
# as five case-group binaries (fresh SA heap per group; the arena does
# not reclaim, and one process cannot hold all 61 cases).
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/runner_provider"
EVIDENCE="${EVIDENCE:-$HOME/workspace/goals/goal/hidden_files/ococ-port-ah2-evidence/runner_provider}"
HOME_TC="$HOME/workspace/toolchain-ocaml-4.14.1/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
OCAMLDEP="${OCAMLDEP:-$HOME_TC/bin/ocamldep.opt}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/goals/goal/hidden_files/sla-frontend-03c8688/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/goals/goal/hidden_files/bear-bin-bce7ff5/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-600000000}"
export SHELL=/bin/bash
mkdir -p "$EVIDENCE"
WORK="$EVIDENCE/work"
# Resumable: RP_GROUPS selects the groups to (re)build this run;
# group outputs persist under $WORK/g<G>.out and the SLA text is
# assembled from all group outputs at the end, so an interrupted
# run resumes from the first missing group instead of restarting
# at group 1. (Not GROUPS: that is a bash builtin array.)
ALL_GROUPS="1 2 3 3b 4 5 5b 6 7 8 8b 8c 9 9b 9c 9d 9e 9f 9g 9h 9i 9j 10a 10b 10c 10d 11"
RP_GROUPS="${RP_GROUPS:-$ALL_GROUPS}"
mkdir -p "$WORK" "$EVIDENCE/tmp" "$EVIDENCE/sacache"
export TMPDIR="$EVIDENCE/tmp"
FIXDIR="$EVIDENCE/fixdir"
export FIXDIR
rm -rf "$FIXDIR"
mkdir -p "$FIXDIR/blobs" "$FIXDIR/xdg/opencode/blobs"
HASH=$(printf 'c%.0s' $(seq 1 64))
printf 'hello-bytes' > "$FIXDIR/blobs/$HASH"
printf 'hello-bytes' > "$FIXDIR/xdg/opencode/blobs/$HASH"
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$CRATE/tests/oracle_src/"*.ml "$WORK/"
timeout 60 "$OCAMLDEP" -sort "$WORK/"*.ml > "$WORK/order.txt" 2> "$EVIDENCE/runner_provider_dep.log" \
  || { echo "OCAMLDEP FAILED"; tail -20 "$EVIDENCE/runner_provider_dep.log"; exit 1; }
python3 - "$WORK" <<'PYEOF'
import sys
work = sys.argv[1]
files = [f.split("/")[-1] for f in open(work + "/order.txt").read().split()]
files = [f for f in files if f not in ("oracle_main.ml", "runner_provider.ml")]
files += ["runner_provider.ml", "oracle_main.ml"]
open(work + "/build_order.txt", "w").write(" ".join(work + "/" + f for f in files))
PYEOF
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma str.cma threads.cma \
  $(cat "$WORK/build_order.txt") \
  > "$EVIDENCE/runner_provider_oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -30 "$EVIDENCE/runner_provider_oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/runner_provider_ocaml.txt" \
  2> "$EVIDENCE/runner_provider_oracle_err.log" \
  || { echo "ORACLE RUN FAILED"; tail -10 "$EVIDENCE/runner_provider_oracle_err.log"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/runner_provider_ocaml.txt")"

YEAR=$(date +%Y)
for G in $RP_GROUPS; do
  step "group $G dump-sa"
  HARNESS_RUN="$CRATE/tests/.harness_run.sla"
  COMMON_RUN="$CRATE/tests/.harness_common_run.sla"
  sed -e "s/YEAR_PLACEHOLDER/$YEAR/" -e "s|FIXDIR_PLACEHOLDER|$FIXDIR|g" \
    "$CRATE/tests/harness_common.sla" > "$COMMON_RUN"
  sed -e 's/harness_common.sla/.harness_common_run.sla/' \
    "$CRATE/tests/harness_g$G.sla" > "$HARNESS_RUN"
  timeout 120 "$TEST_SLA" --dump-sa "$HARNESS_RUN" \
    > "$WORK/g$G.sa" 2> "$EVIDENCE/runner_provider_dump_g$G.err"
  DUMP_RC=$?
  rm -f "$HARNESS_RUN" "$COMMON_RUN"
  [ $DUMP_RC -eq 0 ] || { echo "DUMP g$G FAILED"; tail -30 "$EVIDENCE/runner_provider_dump_g$G.err"; exit 1; }
  step "group $G split + build-asm"
  mkdir -p "$WORK/g$G"
  timeout 120 python3 - "$WORK" "$G" <<'PYEOF' || { echo "SPLIT g$G FAILED"; exit 1; }
import re, sys, os
work, g = sys.argv[1], sys.argv[2]
lines = open(os.path.join(work, "g%s.sa" % g)).read().split("\n")
fn_re = re.compile(r"^@([A-Za-z_][A-Za-z0-9_]*)\((.*)\)\s*->\s*([A-Za-z0-9_]+):$")
starts = []
for i, l in enumerate(lines):
    m = fn_re.match(l)
    if m and m.group(1) != "main":
        starts.append((i, m.group(1), m.group(2), m.group(3)))
main_idx = next(i for i, l in enumerate(lines) if l.startswith("@main"))
header = lines[:starts[0][0]]
bounds = sorted([s[0] for s in starts] + [main_idx])
def chunk_end(i):
    nxt = [b for b in bounds if b > i]
    return nxt[0] if nxt else len(lines)
fns = [(name, args, ret, lines[i:chunk_end(i)]) for (i, name, args, ret) in starts]
main_lines = lines[main_idx:chunk_end(main_idx)]
N = 12
groups = [[] for _ in range(N)]
sizes = [0] * N
for f in fns:
    gi = sizes.index(min(sizes))
    groups[gi].append(f); sizes[gi] += len(f[3])
groups[N - 1].append(("main", "", "i64", main_lines))
all_names = {f[0]: (f[1], f[2]) for f in fns}
outdir = os.path.join(work, "g" + g)
for gi, group in enumerate(groups):
    own = {f[0] for f in group}
    externs = ["@extern %s(%s) -> %s" % (name, args, ret)
               for name, (args, ret) in all_names.items() if name not in own]
    out = header + [""] + externs + [""]
    for f in group:
        out += f[3]
    open(os.path.join(outdir, "part%d.sa" % (gi + 1)), "w").write("\n".join(out))
externs, seen = [], set()
for line in lines:
    if line.startswith("@extern "):
        name = line.split("(")[0].split()[-1]
        if name not in seen:
            seen.add(name); externs.append(line)
open(os.path.join(outdir, "runtime.sa"), "w").write(
    "\n".join(["// generated runtime", "@extern main() -> i64"] + externs) + "\n")
PYEOF
  timeout 120 "$SA" build-asm "$WORK/g$G/runtime.sa" --runtime -o "$WORK/g$G/runtime.s" \
    > "$EVIDENCE/runner_provider_runtime_g$G.err" 2>&1 \
    || { echo "RUNTIME g$G FAILED"; tail -10 "$EVIDENCE/runner_provider_runtime_g$G.err"; exit 1; }
  sed -i 's/SA_HEAP_BYTES, [0-9]*/SA_HEAP_BYTES, 1800000000/' "$WORK/g$G/runtime.s"
  timeout 120 as -o "$WORK/g$G/runtime.o" "$WORK/g$G/runtime.s" \
    || { echo "RUNTIME AS g$G FAILED"; exit 1; }
  PARTS=""
  for p in 1 2 3 4 5 6 7 8 9 10 11 12; do PARTS="$PARTS $WORK/g$G/part$p.sa"; done
  TRY=0
  until timeout 900 "$SA" build-asm $PARTS --object --jobs 1 \
      --cache-dir "$EVIDENCE/sacache" --out-dir "$WORK/g$G" \
      --fn-size-warn 999999 --fn-size-error 1000000 \
      > "$EVIDENCE/runner_provider_build_g$G.err" 2>&1; do
    TRY=$((TRY + 1))
    [ $TRY -ge 3 ] && { echo "BUILD g$G FAILED"; tail -10 "$EVIDENCE/runner_provider_build_g$G.err"; exit 1; }
    step "group $G build retry $TRY (cache resume)"
  done
  OBJS=""
  for p in 1 2 3 4 5 6 7 8 9 10 11 12; do
    timeout 300 as -o "$WORK/g$G/part$p.o" "$WORK/g$G/part$p.s" \
      || { echo "ASSEMBLE g$G part$p FAILED"; exit 1; }
    OBJS="$OBJS $WORK/g$G/part$p.o"
  done
  timeout 120 ld -o "$WORK/g$G/harness" "$WORK/g$G/runtime.o" $OBJS \
    || { echo "LINK g$G FAILED"; exit 1; }
  step "group $G native run"
  (ulimit -s unlimited; timeout 120 "$WORK/g$G/harness" > "$WORK/g$G.out" \
    2> "$EVIDENCE/runner_provider_run_g$G.err") \
    || { echo "RUN g$G FAILED"; tail -10 "$EVIDENCE/runner_provider_run_g$G.err"; exit 1; }
  step "group $G lines: $(wc -l < "$WORK/g$G.out")"
done
: > "$EVIDENCE/runner_provider_sla.txt"
MISSING=""
for G in $ALL_GROUPS; do
  if [ -f "$WORK/g$G.out" ]; then
    cat "$WORK/g$G.out" >> "$EVIDENCE/runner_provider_sla.txt"
  else
    MISSING="$MISSING $G"
  fi
done
step "sla lines: $(wc -l < "$EVIDENCE/runner_provider_sla.txt")"
if [ -n "$MISSING" ]; then
  echo "INCOMPLETE runner_provider native differential: missing groups:$MISSING" \
    | tee "$EVIDENCE/runner_provider_verdict.txt"
  exit 2
fi

if diff -u "$EVIDENCE/runner_provider_ocaml.txt" "$EVIDENCE/runner_provider_sla.txt" \
     > "$EVIDENCE/runner_provider_diff.txt"; then
  echo "PASS runner_provider native differential: $(wc -l < "$EVIDENCE/runner_provider_ocaml.txt") lines, 0 diff" \
    | tee "$EVIDENCE/runner_provider_verdict.txt"
else
  echo "FAIL runner_provider native differential" | tee "$EVIDENCE/runner_provider_verdict.txt"
  head -80 "$EVIDENCE/runner_provider_diff.txt"
  exit 1
fi
step "done"
