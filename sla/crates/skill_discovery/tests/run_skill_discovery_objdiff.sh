#!/usr/bin/env bash
# skill_discovery object-mode differential: OCaml oracle
# (lib/skill_discovery.ml) vs SLA port compiled natively
# (dump-sa -> bear build-asm --object + generated runtime ->
# ld -> native run). Seconds-level route per user rule
# 2026-12-20: every step capped at 120s; a step with no
# progress in 120s is killed and diagnosed, never left to
# burn. Exit 0 iff the canonical outputs are identical.
#
# Oracle caliber: the runner builds a fixed fixture tree
# under $WORK/fix (pre-seeded skill roots under the MD5 of
# the base URL, a source-root-as-file cache, download
# fixtures), exports FIXDIR=$WORK/fix and HOME=$WORK/fix/home
# with XDG_* / OPENCODE_* unset (so Global_paths.current
# resolves inside the fixture), and runs the oracle with
# cwd=$WORK/fix (the cwd Config_discovery.normalize resolves
# relative paths against; the relative-cache scenario depends
# on it). The SLA harness injects the identical tree as
# SdEntry rows under /fix with cwd=/fix; oracle output paths
# are normalized $WORK/fix -> /fix before diffing. Fetch and
# Http_engine.request are scripted per URL with response
# sequences on both sides; SLEEP lines derive from the
# attempt log by fetch_ok's grouping rule with durations
# computed from shared injected Random.float constants
# (Unix.sleepf has no observation channel; the staging token
# is unobservable in final state). Dependency closure:
# lib/json.ml and lib/global_paths.ml verbatim; Instructions
# and Http_engine are verbatim-surface stubs
# (instructions_stub.ml, http_engine_stub.ml).
#
# Env: OCAMLC, TEST_SLA, SA, EVIDENCE.
# P2 face231 third convergence (scheme A, recon relay
# 83148, baseline relay 83168, probe relay 83169): local
# slim SdValue/SdField + local JSONC parser replace
# JsonT/json_find/json_as_string/jsonm_parse, json
# @import deleted (no external SLA consumers, public
# signatures unchanged); widened decode to in-place
# first-match field scans, sdv_find/clone chain deleted;
# dump-sa 177107 -> 65523 lines (6299041 -> 2303412 B,
# -63.0%), probe 72720 (-58.9%), AGGCPY lines 16210 ->
# 3147, over5000 0 -> 0 peak jval_clone 3427 (import)
# -> sdv_parse_value 2753 no raise, oracle 4322 sha
# bcd628ed double-run identical, JS jitless 4322/4322
# 0 diff byte-identical to before, runner gained oracle
# double-run (fresh fixture) + JS leg; GAPS
# P2-skill_discovery-3; native pending xiaomao bear SA
# rerun after face230, WIP not PASS.
# P2 face24 volume convergence: shared sd_push_*/
# h_push_* helpers at 343 push sites; dump-sa 570029
# -> 511293 lines (21257262 -> 19039879 B,
# -10.3%/-10.4%), fn-size over5000 0 -> 0 peak
# sec_fs_b 4546. Oracle 4322 lines sha bcd628ed
# double-run identical; JS node --jitless 4322/4322
# 0 diff byte-identical to before. Runner paths
# modernized + ORACLE_ONLY/SKIP_NATIVE modes; native
# leg pending bear SA rerun (WIP, not PASS).
# P2 face156 second convergence: SdState threaded
# by reference in place (21 src + 137 harness
# params), Out carriers drop the state field,
# SdState-returning helpers return void; dump-sa
# 499921 -> 177107 lines (18612889 -> 6299041 B,
# -64.6%/-66.2%), fn-size over5000 0 -> 0 peak
# jval_clone 3427. Oracle 4322 sha bcd628ed
# double-run identical; JS jitless 4322/4322
# 0 diff byte-identical. Native pending rerun.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/skill_discovery"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/face231-skill_discovery}"
HOME_TC="${HOME_TC:-$HOME/workspace/toolchain/root/usr}"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/goals/goal/hidden_files/bear-bin-6cc121b/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/goals/goal/hidden_files/hark-3heads-20261216/sci-local}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }

step "build oracle"
cp "$REPO_ROOT/lib/json.ml" "$REPO_ROOT/lib/global_paths.ml" "$REPO_ROOT/lib/skill_discovery.ml" "$WORK/"
cp "$CRATE/tests/instructions_stub.ml" "$WORK/instructions.ml"
cp "$CRATE/tests/http_engine_stub.ml" "$WORK/http_engine.ml"
cp "$CRATE/tests/skill_discovery_oracle.ml" "$WORK/"
timeout 120 "$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/json.ml" "$WORK/global_paths.ml" "$WORK/instructions.ml" \
  "$WORK/http_engine.ml" "$WORK/skill_discovery.ml" "$WORK/skill_discovery_oracle.ml" \
  > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/oracle_build.log"; exit 1; }

build_fixture() {
FIX="$1"
H="$(printf %s "http://skills.example.com/" | md5sum | cut -d' ' -f1)"
mkdir -p "$FIX/home" \
  "$FIX/cache/skills/$H/delta" "$FIX/cache/skills/$H/eta" \
  "$FIX/cache/skills/$H/theta" "$FIX/cache/skills/$H/iota" \
  "$FIX/cache/skills/$H/mu" "$FIX/cacheB/skills" "$FIX/dl/adir"
printf 'OLD\n' > "$FIX/cache/skills/$H/delta/SKILL.md"
printf 'STALE\n' > "$FIX/cache/skills/$H/delta/stale.txt"
printf 'OLDV1\n' > "$FIX/cache/skills/$H/eta/SKILL.md"
printf 'v1' > "$FIX/cache/skills/$H/eta/.opencode-version"
printf 'V1\n' > "$FIX/cache/skills/$H/theta/SKILL.md"
printf 'v1' > "$FIX/cache/skills/$H/theta/.opencode-version"
printf 'OLDONLY\n' > "$FIX/cache/skills/$H/theta/old-only.txt"
printf 'V1I\n' > "$FIX/cache/skills/$H/iota/SKILL.md"
printf 'v1' > "$FIX/cache/skills/$H/iota/.opencode-version"
printf 'IAMFILE\n' > "$FIX/cache/skills/$H/lambda"
printf 'BLOCKSUB\n' > "$FIX/cache/skills/$H/mu/sub"
printf 'SRFILE\n' > "$FIX/cacheB/skills/$H"
printf 'HERE\n' > "$FIX/dl/exist.txt"
printf 'BLOCK\n' > "$FIX/dl/block"

}
step "build fixture"
build_fixture "$WORK/fix"
FIX="$WORK/fix"
step "run oracle"
(cd "$FIX" && FIXDIR="$FIX" HOME="$FIX/home" \
  env -u XDG_DATA_HOME -u XDG_CACHE_HOME -u XDG_CONFIG_HOME \
      -u XDG_STATE_HOME -u OPENCODE_CONFIG_DIR -u OPENCODE_TEST_HOME \
      -u OPENCODE_DB -u TMPDIR \
  timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle.txt" 2> "$EVIDENCE/oracle_err.log") \
  || { echo "ORACLE RUN FAILED"; tail -20 "$EVIDENCE/oracle_err.log"; exit 1; }
sed -i "s|$FIX|/fix|g" "$EVIDENCE/oracle.txt"
step "oracle lines: $(wc -l < "$EVIDENCE/oracle.txt")"
# Oracle double-run in a fresh fixture (oracle mutates it).
WORK2="$(mktemp -d)"
build_fixture "$WORK2/fix"
FIX2="$WORK2/fix"
(cd "$FIX2" && FIXDIR="$FIX2" HOME="$FIX2/home" \
  env -u XDG_DATA_HOME -u XDG_CACHE_HOME -u XDG_CONFIG_HOME \
      -u XDG_STATE_HOME -u OPENCODE_CONFIG_DIR -u OPENCODE_TEST_HOME \
      -u OPENCODE_DB -u TMPDIR \
  timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle2.txt" 2> "$EVIDENCE/oracle2_err.log") \
  || { echo "ORACLE RUN2 FAILED"; tail -20 "$EVIDENCE/oracle2_err.log"; exit 1; }
sed -i "s|$FIX2|/fix|g" "$EVIDENCE/oracle2.txt"
cmp "$EVIDENCE/oracle.txt" "$EVIDENCE/oracle2.txt" \
  || { echo "ORACLE DOUBLE-RUN MISMATCH"; exit 1; }
rm -rf "$WORK2"
step "oracle double-run identical"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi

step "dump-sa"
timeout 120 "$TEST_SLA" --dump-sa "$CRATE/tests/skill_discovery_harness.sla" > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP FAILED"; tail -20 "$EVIDENCE/dump.err"; exit 1; }
# JS leg: build-js + node jitless vs oracle.
SA_JS="${SA_JS:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
step "build-js + node"
(ulimit -s unlimited; SA_STD_PATH="$HOME/workspace/sci" SA_MAX_SOURCE_BYTES=536870912 timeout 300 "$SA_JS" --fn-size-error 5000 build-js "$WORK/unit.sa" -o "$EVIDENCE/skill_discovery_harness.mjs") 2> "$EVIDENCE/buildjs.err" \
  || { echo "BUILD-JS FAILED"; tail -5 "$EVIDENCE/buildjs.err"; exit 1; }
timeout 180 node --jitless --stack-size=8000 "$EVIDENCE/skill_discovery_harness.mjs" > "$EVIDENCE/js.txt" 2> "$EVIDENCE/js.err" \
  || { echo "JS RUN FAILED"; tail -5 "$EVIDENCE/js.err"; exit 1; }
if diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/js.txt" > "$EVIDENCE/js_diff.txt"; then
  echo "skill_discovery JS differential: $(wc -l < "$EVIDENCE/js.txt") lines, 0 diff"
else
  echo "skill_discovery JS differential: FAIL"; head -60 "$EVIDENCE/js_diff.txt"; exit 1
fi
if [ "${SKIP_NATIVE:-0}" = "1" ]; then echo "SKIP_NATIVE: oracle double-run + dump-sa + JS only (native leg pending bear SA rerun by xiaomao); not native PASS"; exit 0; fi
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
out = ["// generated: runtime externs + main real signature (73097)",
       f"@extern main() -> {sig}"] + externs
open(sys.argv[2], "w").write("\n".join(out) + "\n")
PYEOF
rkey=$(sha256sum "$WORK/runtime.sa" | cut -c1-16)
if [ ! -f "$EVIDENCE/runtime_${rkey}.o" ]; then
  step "build runtime $rkey"
  timeout 120 "$SA" build-asm "$WORK/runtime.sa" --runtime -o "$WORK/runtime.s" 2> "$EVIDENCE/runtime.err" \
    && sed -i 's/.equ SA_HEAP_BYTES, 268435456/.equ SA_HEAP_BYTES, 2000000000/' "$WORK/runtime.s" \
    && as -o "$EVIDENCE/runtime_${rkey}.o" "$WORK/runtime.s" \
    || { echo "RUNTIME BUILD FAILED"; tail -20 "$EVIDENCE/runtime.err"; exit 1; }
fi
step "build-asm --object"
timeout 120 "$SA" build-asm "$WORK/unit.sa" --object -o "$WORK/unit.s" 2> "$EVIDENCE/build.err" \
  || { echo "BUILD FAILED"; tail -20 "$EVIDENCE/build.err"; exit 1; }
as -o "$WORK/unit.o" "$WORK/unit.s" && ld -o "$WORK/unit.bin" "$WORK/unit.o" "$EVIDENCE/runtime_${rkey}.o" \
  || { echo "LINK FAILED"; exit 1; }
step "native run"
(ulimit -s unlimited; timeout 120 "$WORK/unit.bin" > "$EVIDENCE/sla.txt" 2> "$EVIDENCE/run.err") \
  || { echo "RUN FAILED"; tail -20 "$EVIDENCE/run.err"; exit 1; }
step "sla lines: $(wc -l < "$EVIDENCE/sla.txt")"

if diff -u "$EVIDENCE/oracle.txt" "$EVIDENCE/sla.txt" > "$EVIDENCE/diff.txt"; then
  echo "PASS skill_discovery object-mode differential: $(wc -l < "$EVIDENCE/oracle.txt") lines, 0 diff" | tee "$EVIDENCE/verdict.txt"
else
  echo "FAIL skill_discovery object-mode differential" | tee "$EVIDENCE/verdict.txt"
  head -80 "$EVIDENCE/diff.txt"
  exit 1
fi
step "done"
