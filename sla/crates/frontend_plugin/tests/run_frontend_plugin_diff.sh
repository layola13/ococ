#!/usr/bin/env bash
# frontend_plugin whole+object differential.
#
# Oracle: lib/frontend_plugin.ml + lib/json.ml extracted
# verbatim from git e5af7620 (181 baseline), compiled with
# tests/frontend_plugin_oracle.ml (ocamlopt, OCaml 4.14.1),
# run TWICE on fresh identical fixture trees, byte-identical
# required. The fixture generates real fake renderer
# scripts (hello line + scripted reply queue, received
# NDJSON lines logged) plus the discover directory tree;
# the oracle spawns them for real. SLA:
# tests/frontend_plugin_harness.sla mirrors the oracle rows
# with the same scripts injected into FepTransport;
# dump-sa -> bear build-asm whole route and --object +
# runtime route, each on its own fresh fixture tree.
# fn-size peak < 5000 and SA_HEAP_BYTES=1900000000 on
# every route.
#
# Env overrides: TEST_SLA, SA, OCAMLOPT, EVIDENCE, SA_STD_PATH.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/frontend_plugin"
SIBLING="$(dirname "$REPO_ROOT")"
TEST_SLA="${TEST_SLA:-$SIBLING/sla-frontend/_build/default/test/test_sla.exe}"
SA="${SA:-$SIBLING/bear-sa/_build/default/bin/main.exe}"
OCAMLOPT="${OCAMLOPT:-$(command -v ocamlopt || true)}"
if [ -z "$OCAMLOPT" ] && [ -x "$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt" ]; then
  OCAMLOPT="$SIBLING/toolchain-ocaml-4.14.1/root/usr/bin/ocamlopt.opt"
  export OCAMLLIB="${OCAMLLIB:-$SIBLING/toolchain-ocaml-4.14.1/root/usr/lib/ocaml}"
  export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
fi
EVIDENCE="${EVIDENCE:-$SIBLING/ae11-evidence-s14-2-frontend_plugin}"
REV="${FRONTEND_PLUGIN_REV:-e5af76204ac321e545ba905b472d30f57ea6de2b}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export SA_MAX_SOURCE_BYTES="${SA_MAX_SOURCE_BYTES:-268435456}"
if [ -z "${SA_STD_PATH:-}" ] && [ -d "$SIBLING/sci-std" ]; then
  export SA_STD_PATH="$SIBLING/sci-std"
fi
t0=$(date +%s)
step() { echo "[$(date +%T)] $1 (elapsed $(( $(date +%s) - t0 ))s)"; }
fail() { echo "FAIL frontend_plugin differential: $1" | tee "$EVIDENCE/verdict.txt"; exit 1; }

# ---- fixture builder (fake renderers + discover tree) ----
cat > "$WORK/fixture.py" <<'PYEOF'
import json, os, sys

RENDERER = """#!/usr/bin/env python3
import json, os, sys
here = os.path.dirname(os.path.abspath(sys.argv[0]))
with open(os.path.join(here, "config.json")) as f:
    cfg = json.load(f)
if cfg.get("hello") is None:
    sys.exit(0)
sys.stdout.write(cfg["hello"] + "\\n")
sys.stdout.flush()
if cfg.get("exit_after_hello"):
    sys.exit(0)
replies = list(cfg.get("replies") or [])
for line in sys.stdin:
    with open(os.path.join(here, "log.txt"), "a") as f:
        f.write(line if line.endswith("\\n") else line + "\\n")
    if not replies:
        sys.exit(0)
    reply = replies.pop(0)
    if reply is None:
        sys.stdout.close()
        sys.exit(0)
    sys.stdout.write(reply + "\\n")
    sys.stdout.flush()
"""

def renderer(root, rel, hello, replies=None, exit_after=False, executable=True):
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(RENDERER)
    if executable:
        os.chmod(path, 0o755)
    cfg = {"hello": hello, "replies": replies or [],
           "exit_after_hello": exit_after}
    with open(os.path.join(os.path.dirname(path), "config.json"), "w") as f:
        json.dump(cfg, f)

GOOD_REPLIES = [
    '{"type":"frame_result","settled":["s1","s2"],"live":["l1"],"footer":["f1",2,"f2"],"cursorRow":3,"cursorCol":-2,"action":"load-older"}',
    '{"type":"frame_result","settled":["s3"],"live":[],"footer":[],"cursorRow":"5","cursorCol":0}',
    '{"type":"frame_result","settled":["only"],"live":[],"footer":["f"],"cursorRow":0,"cursorCol":1}',
    '{"type":"frame_result","settled":["only"],"live":["l1"],"footer":[],"cursorRow":1,"cursorCol":1,"action":"x"}',
    '{"type":"nope"}',
    '{"type":"frame_result","settled":["second"],"live":[],"footer":[],"cursorRow":2,"cursorCol":2}',
    '{"action":"modal"}',
    '{"action":"unmodal"}',
    '{"action":"scroll"}',
    '{"type":"key_result"}',
    '{"type":"cap_result","value":42}',
    'not json',
    '[1,2]',
    '{"type":"x"} extra',
    '{"type":"ok", /*c*/ "n":7}',
    '{"type":"first","type":"second","n":1,"n":2}',
]

def build(root):
    r = lambda name, hello, replies=None, **kw: renderer(
        root, f"renderers/{name}/frontend", hello, replies, **kw)
    r("minimal", '{"type":"hello"}')
    r("wrongtypes", '{"type":"hello","name":42,"exitSlashes":"x","keys":[1,true],"sessionId":7,"globalSession":"true","title":null,"blockers":1}')
    r("boolfalse", '{"type":"hello","name":"bf","globalSession":false,"blockers":false}')
    r("duphello", '{"type":"hello","name":"first","name":"second","globalSession":false,"globalSession":true}')
    r("commenthello", '{/*c*/"type":"hello","name":"commented"}')
    r("badtype", '{"type":"bye","name":"x"}')
    r("notype", '{"name":"x"}')
    r("arrayhello", '[1,2]')
    r("garbagehello", 'not json')
    r("eofhello", None)
    r("good", '{"type":"hello","name":"plug","exitSlashes":["/exit",1,"/quit"],"keys":["ctrl+c","tab"],"sessionId":"ses_1","globalSession":true,"title":"Title","blockers":true}', GOOD_REPLIES)
    r("eofreply", '{"type":"hello","name":"eofr"}', [None])
    r("exitafter", '{"type":"hello","name":"exiter"}', exit_after=True)
    r("nonexec", '{"type":"hello","name":"nope"}', executable=False)
    renderer(root, "home/.config/opencode/plugin/aaa/frontend",
             '{"type":"hello","name":"other"}')
    renderer(root, "home/.config/opencode/plugin/broken/frontend", None)
    os.makedirs(f"{root}/home/.config/opencode/plugin/nofrontend", exist_ok=True)
    os.makedirs(f"{root}/home/.config/opencode/plugin/dangle", exist_ok=True)
    os.symlink("no-such-target",
               f"{root}/home/.config/opencode/plugin/dangle/frontend")
    renderer(root, "home/.config/opencode/plugins/bbb/frontend",
             '{"type":"hello","name":"target"}',
             ['{"type":"frame_result","settled":["hi"],"live":[],"footer":[],"cursorRow":0,"cursorCol":0}',
              '{"action":"modal"}'])
    renderer(root, "cwd/.opencode/plugin/ccc/frontend",
             '{"type":"hello","name":"cwdplug"}')
    renderer(root, "cwd/.opencode/plugins/ddd/frontend",
             '{"type":"hello","name":"target"}')
    renderer(root, "xdgconfig/opencode/plugin/eee/frontend",
             '{"type":"hello","name":"xdgplug"}')
    renderer(root, "cwd2/.config/opencode/plugin/fff/frontend",
             '{"type":"hello","name":"homeplug"}')
    renderer(root, "cwd2/.opencode/plugins/ggg/frontend",
             '{"type":"hello","name":"homeplug"}')
    os.makedirs(f"{root}/emptyhome", exist_ok=True)

build(sys.argv[1])
PYEOF

run_case() { # $1=fixture root  $2=output file  rest=command
  local root="$1" out="$2"; shift 2
  python3 "$WORK/fixture.py" "$root" || fail "fixture build $root"
  (cd "$root" && env -i PATH="$PATH" TZ=Asia/Shanghai \
     FIXDIR="$root" \
     timeout 120 "$@") > "$out" 2> "$out.err" \
    || { tail -5 "$out.err"; fail "run $out"; }
}

# ---- oracle: verbatim extract, compile, double run ----
step "extract oracle @${REV:0:8}"
for m in frontend_plugin json; do
  git -C "$REPO_ROOT" show "$REV:lib/$m.ml" > "$WORK/$m.ml" \
    || fail "git extract $m"
done
cp "$CRATE/tests/frontend_plugin_oracle.ml" "$WORK/"
step "build oracle"
timeout 300 "$OCAMLOPT" -thread -I "$WORK" -o "$WORK/oracle" \
  unix.cmxa threads.cmxa "$WORK/json.ml" "$WORK/frontend_plugin.ml" \
  "$WORK/frontend_plugin_oracle.ml" > "$EVIDENCE/oracle_build.log" 2>&1 \
  || { tail -20 "$EVIDENCE/oracle_build.log"; fail "oracle build"; }
run_case "$WORK/fix-oracle1" "$EVIDENCE/oracle_run1.txt" "$WORK/oracle"
run_case "$WORK/fix-oracle2" "$EVIDENCE/oracle_run2.txt" "$WORK/oracle"
cmp -s "$EVIDENCE/oracle_run1.txt" "$EVIDENCE/oracle_run2.txt" \
  || fail "oracle double-run not byte-identical"
step "oracle lines: $(wc -l < "$EVIDENCE/oracle_run1.txt") (double-run identical)"

# ---- SLA harness: dump-sa + fn-size peak ----
step "dump-sa"
(cd "$REPO_ROOT" && timeout 300 "$TEST_SLA" --dump-sa \
  "$CRATE/tests/frontend_plugin_harness.sla") > "$WORK/unit.sa" \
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
  echo "PASS frontend_plugin whole+object differential: $lines lines, 0 diff, $(cat "$EVIDENCE/fn_size.txt" | tr -d '\n'), heap SA_HEAP_BYTES=1900000000" \
    | tee "$EVIDENCE/verdict.txt"
else
  fail "output mismatch (see diff_*.txt)"
fi
step "done"
