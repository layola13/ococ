#!/usr/bin/env bash
# codex_clean whole+object differential.
#
# Oracle: lib/codex_clean.ml + lib/global_paths.ml extracted
# verbatim from git e5af7620 (181 baseline), compiled with
# tests/codex_clean_oracle.ml (ocamlopt, OCaml 4.14.1), run
# TWICE on fresh identical fixture trees, byte-identical
# required. SLA: tests/codex_clean_harness.sla mirrors the
# oracle rows; dump-sa -> bear build-asm whole route and
# --object + runtime route, each on its own fresh fixture
# tree. Fixture trees (files, dirs, symlinks, backup
# collisions, defaults config/cwd) are built identically per
# run; after each run the tree state (paths, types, symlink
# targets, file contents; stamp digits normalized, collide /
# injected scenario dirs excluded) is appended to that run's
# output before diffing. fn-size peak < 5000 and
# SA_HEAP_BYTES=1900000000 on every route.
#
# Env overrides: TEST_SLA, SA, OCAMLOPT, EVIDENCE, SA_STD_PATH.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/codex_clean"
SIBLING="$(dirname "$REPO_ROOT")"
TEST_SLA="${TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$SIBLING/bear-sa/_build/default/bin/main.exe}"
OCAMLOPT="${OCAMLOPT:-$(command -v ocamlopt || true)}"
if [ -z "$OCAMLOPT" ] && [ -x "$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt" ]; then
  OCAMLOPT="$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt"
  export OCAMLLIB="${OCAMLLIB:-$SIBLING/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
  export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
fi
EVIDENCE="${EVIDENCE:-$SIBLING/ae11-evidence-s14-1-codex_clean}"
REV="${CODEX_CLEAN_REV:-e5af76204ac321e545ba905b472d30f57ea6de2b}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-268435456}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then
  export SA_STD_PATH="$SIBLING/sci-std"
fi
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
fail() { echo "FAIL codex_clean differential: $1" | tee "$EVIDENCE/verdict.txt"; exit 1; }

# ---- fixture builder + tree listing (python) ----
cat > "$WORK/fixture.py" <<'PYEOF'
import os, re, sys

def w(path, content):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(content)

def build(root):
    # s_bp: backup_path candidates for stamp 20261221-120000
    w(f"{root}/s_bp/free.json", "free")
    w(f"{root}/s_bp/one.json", "one")
    w(f"{root}/s_bp/one.json.bak-20261221-120000", "b")
    w(f"{root}/s_bp/two.json", "two")
    w(f"{root}/s_bp/two.json.bak-20261221-120000", "b0")
    w(f"{root}/s_bp/two.json.bak-20261221-120000-1", "b1")
    w(f"{root}/s_bp/gap.json", "gap")
    w(f"{root}/s_bp/gap.json.bak-20261221-120000-1", "b1")
    # s_empty
    os.makedirs(f"{root}/s_empty/config", exist_ok=True)
    os.makedirs(f"{root}/s_empty/cwd", exist_ok=True)
    # s_one
    w(f"{root}/s_one/config/codex-skin.json", "skin-one")
    os.makedirs(f"{root}/s_one/cwd", exist_ok=True)
    # s_all: all four targets (plugin/codex-skin as a directory
    # on the config side, a file on the cwd side)
    w(f"{root}/s_all/config/codex-skin.json", "cfg-json")
    w(f"{root}/s_all/config/plugin/codex-skin/inner.txt", "inner")
    w(f"{root}/s_all/cwd/.opencode/codex-skin.json", "cwd-json")
    w(f"{root}/s_all/cwd/.opencode/plugin/codex-skin", "cwd-plugin")
    # s_dedup: config == cwd/.opencode
    w(f"{root}/s_dedup/work/.opencode/codex-skin.json", "dedup-json")
    w(f"{root}/s_dedup/work/.opencode/plugin/codex-skin", "dedup-plugin")
    # s_links: live symlink target + dangling symlink target
    w(f"{root}/s_links/real.json", "real-target")
    os.makedirs(f"{root}/s_links/config", exist_ok=True)
    os.symlink("../real.json", f"{root}/s_links/config/codex-skin.json")
    os.makedirs(f"{root}/s_links/cwd/.opencode", exist_ok=True)
    os.symlink("no-such-target",
               f"{root}/s_links/cwd/.opencode/codex-skin.json")
    # defaults: OPENCODE_CONFIG_DIR + process cwd
    w(f"{root}/defconfig/codex-skin.json", "def-json")
    w(f"{root}/defcwd/.opencode/plugin/codex-skin", "def-plugin")
    os.makedirs(f"{root}/home", exist_ok=True)
    # collide attempts are created by the programs themselves
    os.makedirs(f"{root}/s_collide", exist_ok=True)
    # injected-core counterparts (oracle runs these for real;
    # the SLA side injects, so they are excluded from listing)
    os.makedirs(f"{root}/s_inj_empty/config", exist_ok=True)
    os.makedirs(f"{root}/s_inj_empty/cwd", exist_ok=True)
    w(f"{root}/s_inj_one/config/codex-skin.json", "skin-one")
    os.makedirs(f"{root}/s_inj_one/cwd", exist_ok=True)
    w(f"{root}/s_inj_all/config/codex-skin.json", "cfg-json")
    w(f"{root}/s_inj_all/config/plugin/codex-skin/inner.txt", "inner")
    w(f"{root}/s_inj_all/cwd/.opencode/codex-skin.json", "cwd-json")
    w(f"{root}/s_inj_all/cwd/.opencode/plugin/codex-skin", "cwd-plugin")
    w(f"{root}/s_inj_dedup/work/.opencode/codex-skin.json", "dedup-json")
    w(f"{root}/s_inj_dedup/work/.opencode/plugin/codex-skin",
      "dedup-plugin")
    os.makedirs(f"{root}/s_inj_fail/config", exist_ok=True)
    os.makedirs(f"{root}/s_inj_fail/cwd", exist_ok=True)

STAMP = re.compile(r"\.bak-\d{8}-\d{6}")

def listing(root):
    rows = []
    for dirpath, dirnames, filenames in os.walk(root):
        rel = os.path.relpath(dirpath, root)
        parts = [] if rel == "." else rel.split(os.sep)
        if parts and (parts[0] == "s_collide"
                      or parts[0].startswith("s_inj_")):
            dirnames[:] = []
            continue
        for name in sorted(dirnames + filenames):
            p = os.path.join(dirpath, name)
            r = os.path.relpath(p, root)
            r = STAMP.sub(".bak-STAMP", r)
            if os.path.islink(p):
                rows.append(f"tree {r} -> {os.readlink(p)}")
            elif os.path.isdir(p):
                rows.append(f"tree {r}/")
            else:
                with open(p, "rb") as f:
                    rows.append(f"tree {r} = {f.read().decode()}")
    return "\n".join(sorted(rows)) + "\n"

if sys.argv[1] == "build":
    build(sys.argv[2])
elif sys.argv[1] == "list":
    sys.stdout.write(listing(sys.argv[2]))
PYEOF

run_case() { # $1=fixture root  $2=output file  rest=command
  local root="$1" out="$2"; shift 2
  python3 "$WORK/fixture.py" build "$root" || fail "fixture build $root"
  (cd "$root/defcwd" && env -i PATH="$PATH" TZ=Asia/Shanghai \
     HOME="$root/home" FIXDIR="$root" \
     OPENCODE_CONFIG_DIR="$root/defconfig" \
     timeout 120 "$@") > "$out" 2> "$out.err" \
    || { tail -5 "$out.err"; fail "run $out"; }
  python3 "$WORK/fixture.py" list "$root" >> "$out"
}

# ---- oracle: verbatim extract, compile, double run ----
step "extract oracle @${REV:0:8}"
for m in codex_clean global_paths; do
  git -C "$REPO_ROOT" show "$REV:lib/$m.ml" > "$WORK/$m.ml" \
    || fail "git extract $m"
done
cp "$CRATE/tests/codex_clean_oracle.ml" "$WORK/"
step "build oracle"
timeout 300 "$OCAMLOPT" -thread -I "$WORK" -o "$WORK/oracle" \
  unix.cmxa threads.cmxa "$WORK/global_paths.ml" "$WORK/codex_clean.ml" \
  "$WORK/codex_clean_oracle.ml" > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { tail -20 "$EVIDENCE/oracle_build.log"; fail "oracle build"; }
run_case "$WORK/fix-oracle1" "$EVIDENCE/oracle_run1.txt" "$WORK/oracle"
run_case "$WORK/fix-oracle2" "$EVIDENCE/oracle_run2.txt" "$WORK/oracle"
cmp -s "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/oracle_run2.txt" \
  || fail "oracle double-run not byte-identical"
step "oracle lines: $(wc -l < "$EVIDENCE/oracle_run1.txt") (double-run identical)"

# ---- SLA harness: dump-sa + fn-size peak ----
step "dump-sa"
(cd "$REPO_ROOT" && timeout 300 "$TEST_SLA" --dump-sa \
  "$CRATE/tests/codex_clean_harness.sla") > "$WORK/unit.sa" \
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
  echo "PASS codex_clean whole+object differential: $lines lines, 0 diff, $(cat "$EVIDENCE/fn_size.txt" | tr -d '\n'), heap SA_HEAP_BYTES=1900000000" \
    | tee "$EVIDENCE/verdict.txt"
else
  fail "output mismatch (see diff_*.txt)"
fi
step "done"
