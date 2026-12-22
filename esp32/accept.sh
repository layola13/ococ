#!/usr/bin/env bash
# esp32 branch acceptance on desktop:
#   1. esp32 unit/flow tests (no network)
#   2. real-model chat + tool round trip through SERVER mode
#      (`opencode serve` + `opencode api`), the verified path
#      documented in docs/esp32.md.
# Usage: esp32/accept.sh [model]   (default opencode/subq-savant-1.4-free)
set -uo pipefail
cd "$(dirname "$0")/.."
export OPAMROOT="${OPAMROOT:-$HOME/.opam}"
eval "$(opam env --switch=default)"
MODEL="${1:-opencode/subq-savant-1.4-free}"
BIN=./_build/default/bin/main.exe
HOME_DIR=${HOME_DIR:-/tmp/opencode/home_accept}
PORT=${PORT:-4133}
PROJ=/tmp/opencode/accept_proj
mkdir -p "$HOME_DIR" "$PROJ"
printf 'secret is KILOWATT\n' > "$PROJ/notes.txt"
fail=0

step() { printf '\n== %s ==\n' "$1"; }

step "build"
dune build bin/main.exe esp32/e2e_main.exe test/test_esp32_backend.exe \
  test/test_esp32_host.exe test/test_esp32_flow.exe || exit 1

step "esp32 tests"
for t in test_esp32_backend test_esp32_host test_esp32_flow; do
  if ./_build/default/test/$t.exe >/dev/null 2>&1; then echo "$t OK"
  else echo "$t FAIL"; fail=1; fi
done

step "server mode (real model: $MODEL)"
SQREQ=${OPENCODE_SQREQUEST:-$(pwd)/dist-bin/sqrequest}
HOME="$HOME_DIR" OPENCODE_SQREQUEST="$SQREQ" nohup "$BIN" serve --port "$PORT" > /tmp/opencode/accept_serve.log 2>&1 &
SPID=$!
cleanup() { kill "$SPID" 2>/dev/null; }
trap cleanup EXIT
sleep 5
PW=$(grep -o "server password .*" /tmp/opencode/accept_serve.log | awk '{print $3}')
api() { HOME="$HOME_DIR" OPENCODE_PASSWORD="$PW" "$BIN" api "$@" \
  --server "http://127.0.0.1:$PORT" 2>/dev/null; }
SID=$(api POST /api/session -d "{\"agent\":\"build\",\"model\":{\"providerID\":\"opencode\",\"id\":\"${MODEL#opencode/}\"},\"location\":{\"directory\":\"$PROJ\"}}" \
  | grep -o '"id":"ses_[^"]*"' | head -1 | cut -d'"' -f4)
echo "session: $SID"
if [ -z "$SID" ]; then echo "RESULT: FAIL (no session)"; exit 1; fi
api POST "/api/session/$SID/prompt" \
  -d '{"text":"Read notes.txt in the current directory and tell me the secret word."}' >/dev/null
state=running
for _ in $(seq 1 30); do
  sleep 5
  if api GET "/api/session/$SID/message" | grep -q '"type":"idle"'; then state=idle; break; fi
done
echo "turn state: $state"
api GET "/api/session/$SID/message" > /tmp/opencode/accept_msgs.json
python3 - << 'PY'
import json
raw = open('/tmp/opencode/accept_msgs.json').read()
j = json.loads(raw[raw.find('{'):])
texts, tools, errors = [], [], []
for m in j.get('data', []):
    if m.get('type') == 'assistant':
        for c in m.get('content', []):
            if c.get('type') == 'text': texts.append(c.get('text', ''))
            if c.get('type') == 'tool': tools.append(c.get('name'))
    if m.get('error'): errors.append(m['error'].get('type'))
print('tools called:', tools)
print('reply:', ' '.join(texts)[:400])
print('errors:', errors)
ok = 'read' in tools and 'KILOWATT' in ' '.join(texts) and not errors
print('RESULT:', 'PASS' if ok else 'FAIL')
raise SystemExit(0 if ok else 1)
PY
[ $? -ne 0 ] && fail=1
exit $fail
