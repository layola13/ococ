#!/usr/bin/env python3
"""Question custom-answer residue check (user 2027-01-02):
mock model asks a question with 3 options, user types own
answer on the custom row and submits; the panel must vanish
with no ghost rows and the answer lands once."""
import json, os, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAIN = os.environ.get("OCOC_MAIN",
                      os.path.join(ROOT, "_build/default/bin/main.exe"))
failures = []
requests = []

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
        body = b'{"object":"list","data":[{"id":"mock-1","object":"model"}]}'
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        text = raw.decode('utf-8', 'replace')
        requests.append(text)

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
                content = "question check"
                self.wfile.write(chunk({"role": "assistant",
                                        "content": content}))
                self.wfile.write(chunk({}, "stop"))
            elif "CUSTOM_ANSWER_MARKER" in text or '"role":"tool"' in text \
                    or '"role": "tool"' in text:
                self.wfile.write(chunk({"role": "assistant",
                                        "content": "GOT_ANSWER_DONE"}))
                self.wfile.write(chunk({}, "stop",
                                       {"prompt_tokens": 100,
                                        "completion_tokens": 10,
                                        "total_tokens": 110}))
            else:
                args = json.dumps({"questions": [{
                    "question": "Which target should we push to?",
                    "header": "Push target",
                    "options": [
                        {"label": "Push to humanoc",
                         "description": "three branches to humanoc"},
                        {"label": "Use origin account",
                         "description": "login with write access"},
                        {"label": "Create bob fork",
                         "description": "fork under layola13"}]}]})
                self.wfile.write(chunk({"role": "assistant", "tool_calls": [
                    {"index": 0, "id": "call_q1", "type": "function",
                     "function": {"name": "question", "arguments": ""}}]}))
                self.wfile.write(chunk({"tool_calls": [
                    {"index": 0, "function": {"arguments": args}}]}))
                self.wfile.write(chunk({}, "tool_calls"))
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

server = ThreadingHTTPServer(('127.0.0.1', 0), Mock)
port = server.server_address[1]
threading.Thread(target=server.serve_forever, daemon=True).start()

home = tempfile.mkdtemp(prefix="qcustom-home-")
proj = tempfile.mkdtemp(prefix="qcustom-proj-")
cfgdir = os.path.join(home, ".config", "opencode")
os.makedirs(cfgdir)
config = {"model": "mock/mock-1",
          "provider": {"mock": {
              "npm": "@ai-sdk/openai-compatible", "name": "Mock",
              "options": {"baseURL": f"http://127.0.0.1:{port}/v1",
                          "apiKey": "test"},
              "models": {"mock-1": {
                  "name": "mock-1",
                  "limit": {"context": 200000, "output": 32000}}}}}}
with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
    json.dump(config, f)
subprocess.run(["git", "init", "-q", proj], check=False)

SESS = "qcustom-check"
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

tmux("kill-session", "-t", SESS)
try:
    tmux("new-session", "-d", "-s", SESS, "-x", "160", "-y", "45",
         "-c", proj, MAIN)
    time.sleep(6)
    keys("-l", "ASK_ME please", sec=1.5)
    keys("Enter", sec=1)
    check("question panel opens", wait_for("Which target"), capture()[-2000:])
    screen = capture()
    print("---- panel ----\n" + screen)
    # move to custom row (4th) and type own answer
    keys("Down", sec=0.5)
    keys("Down", sec=0.5)
    keys("Down", sec=0.5)
    keys("-l", "CUSTOM_ANSWER_MARKER 之前就是推送到eevee-render分支，" + "很长的自定义答案继续写" * 8, sec=1.5)
    screen = capture()
    print("---- typed ----\n" + screen)
    check("custom text visible", "CUSTOM_ANSWER_MARKER" in screen, screen)
    keys("Enter", sec=2)
    check("answer reply lands", wait_for("GOT_ANSWER_DONE", 30),
          capture()[-3000:])
    time.sleep(2)
    screen = capture()
    print("---- after submit ----\n" + screen)
    check("panel gone", "enter submit" not in screen
          and "Type your own answer" not in screen, screen)
    check("no option residue", "Push to humanoc" not in screen
          and "Create bob fork" not in screen, screen)
    check("custom row residue absent",
          screen.count("CUSTOM_ANSWER_MARKER") <= 1, screen)
    # composer usable again, no leftover text
    keys("-l", "SECOND_MSG", sec=1.5)
    screen = capture()
    check("composer clean", "SECOND_MSG" in screen
          and "CUSTOM_ANSWER_MARKER eevee-renderSECOND" not in screen,
          screen)
    keys("C-c", sec=0.5)
    keys("C-c", sec=1)
finally:
    tmux("kill-session", "-t", SESS)

print("FAILURES:", failures if failures else "none")
sys.exit(1 if failures else 0)
