#!/usr/bin/env python3
"""Sidebar Models per-model fold check (user 2027-01-02):
only the current model defaults expanded, others fold to a
summary row; clicking a model row toggles it. Mock provider
with two models, real TUI in tmux 160x45."""
import json, os, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAIN = os.environ.get("OCOC_MAIN",
                      os.path.join(ROOT, "_build/default/bin/main.exe"))
failures = []

def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label +
          ((" :: " + str(detail)) if detail and not cond else ""))
    if not cond:
        failures.append(label)
    sys.stdout.flush()

class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        body = (b'{"object":"list","data":['
                b'{"id":"mock-1","object":"model"},'
                b'{"id":"mock-2","object":"model"}]}')
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        text = raw.decode('utf-8', 'replace')

        def chunk(delta, finish=None, usage=None):
            payload = {"id": "c1", "object": "chat.completion.chunk",
                       "created": 1, "model": "mock",
                       "choices": [{"index": 0, "delta": delta,
                                    "finish_reason": finish}]}
            if usage:
                payload["usage"] = usage
            return ("data: " + json.dumps(payload) + "\n\n").encode()

        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()
        try:
            if "Reply with only the title" in text:
                content = "fold check"
            elif "FIRST_TASK" in text and "SECOND_TASK" not in text:
                content = "FIRST_DONE"
            else:
                content = "SECOND_DONE"
            self.wfile.write(chunk({"role": "assistant",
                                    "content": content}))
            self.wfile.write(chunk({}, "stop",
                                   {"prompt_tokens": 3000,
                                    "completion_tokens": 100,
                                    "total_tokens": 3100}))
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

server = ThreadingHTTPServer(('127.0.0.1', 0), Mock)
port = server.server_address[1]
threading.Thread(target=server.serve_forever, daemon=True).start()

home = tempfile.mkdtemp(prefix="modelfold-home-")
proj = tempfile.mkdtemp(prefix="modelfold-proj-")
cfgdir = os.path.join(home, ".config", "opencode")
os.makedirs(cfgdir)
models = {name: {"name": name,
                 "limit": {"context": 200000, "output": 32000}}
          for name in ("mock-1", "mock-2")}
with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
    json.dump({"model": "mock/mock-1",
               "provider": {"mock": {
                   "npm": "@ai-sdk/openai-compatible", "name": "Mock",
                   "options": {"baseURL": f"http://127.0.0.1:{port}/v1",
                               "apiKey": "test"},
                   "models": models}}}, f)
subprocess.run(["git", "init", "-q", proj], check=False)

SESS = "modelfold-check"
env = dict(os.environ, HOME=home, TERM="xterm-256color",
           OPENCODE_CONFIG_DIR=cfgdir,
           XDG_CONFIG_HOME=os.path.join(home, ".config"),
           XDG_DATA_HOME=os.path.join(home, ".local", "share"),
           XDG_CACHE_HOME=os.path.join(home, ".cache"),
           XDG_STATE_HOME=os.path.join(home, ".local", "state"))

def tmux(*args):
    return subprocess.run(["tmux"] + list(args), env=env,
                          capture_output=True, text=True)

def capture():
    return tmux("capture-pane", "-t", SESS, "-p").stdout

def wait_for(needle, timeout=30):
    end = time.time() + timeout
    while time.time() < end:
        if needle in capture():
            return True
        time.sleep(0.4)
    return needle in capture()

def keys(*args, sec=1.0):
    tmux("send-keys", "-t", SESS, *args)
    time.sleep(sec)

def click(x, y, sec=1.0):
    for suffix in ("M", "m"):
        seq = f"\x1b[<0;{x + 1};{y + 1}{suffix}".encode()
        tmux("send-keys", "-t", SESS, "-H",
             *[f"{b:02x}" for b in seq])
        time.sleep(0.2)
    time.sleep(sec)

tmux("kill-session", "-t", SESS)
try:
    tmux("new-session", "-d", "-s", SESS, "-x", "160", "-y", "45",
         "-c", proj, MAIN)
    time.sleep(6)
    keys("-l", "FIRST_TASK hello", sec=1.5)
    keys("Enter", sec=1)
    check("first reply", wait_for("FIRST_DONE"), capture()[-2000:])
    keys("-l", "/model", sec=1.5)
    keys("Enter", sec=2)
    keys("-l", "mock-2", sec=1.5)
    keys("Enter", sec=2)
    click(20, 40)
    for _ in range(3):
        keys("-l", "SECOND_TASK hello", sec=1.5)
        if "SECOND_TASK" in capture():
            break
    keys("Enter", sec=1)
    check("second reply", wait_for("SECOND_DONE"), capture()[-2000:])
    time.sleep(2)
    screen = capture()
    check("current model expanded",
          "▼ mock/mock-2" in screen, screen)
    check("other model folded",
          "▶ mock/mock-1" in screen, screen)
    # click the folded mock-1 row in the sidebar (x > 100)
    row = None
    for i, line in enumerate(screen.splitlines()):
        if "▶ mock/mock-1" in line:
            row = i
            break
    check("folded row located", row is not None, screen)
    if row is not None:
        click(125, row)
        screen = capture()
        check("click expands folded model",
              "▼ mock/mock-1" in screen, screen)
        check("current stays expanded",
              "▼ mock/mock-2" in screen, screen)
finally:
    tmux("kill-session", "-t", SESS)

print("FAILURES:", failures if failures else "none")
sys.exit(1 if failures else 0)
