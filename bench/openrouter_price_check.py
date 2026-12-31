#!/usr/bin/env python3
"""OpenRouter price fetch check (user 2026-12-31): open the
Token prices panel, Fetch OpenRouter prices (mock endpoint
via OPENCODE_OPENROUTER_MODELS_URL), apply one fetched
model's prices to the draft, hand-edit one rate, Save,
Cost recomputes and the saved price is manual.
Mock provider with usage, real TUI in pty, 160x40."""
import fcntl, json, os, pty, re, select, struct, subprocess, sys
import tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
failures = []

def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label + ((" :: " + str(detail)) if detail and not cond else ""))
    if not cond: failures.append(label)
    sys.stdout.flush()

class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        if self.path.startswith('/or-models'):
            body = json.dumps({"data":[
              {"id":"anthropic/claude-test-4.5","name":"Claude Test 4.5",
               "architecture":{"output_modalities":["text"]},
               "pricing":{"prompt":"0.000003","completion":"0.000015",
                          "input_cache_read":"0.0000003"}},
              {"id":"openai/gpt-test","name":"GPT Test",
               "architecture":{"output_modalities":["text"]},
               "pricing":{"prompt":"0.000002","completion":"0.00001",
                          "overrides":[{"min_prompt_tokens":272000,
                            "prompt":"0.000004","completion":"0.00002"}]}},
              {"id":"openai/gpt-test:free","name":"free",
               "architecture":{"output_modalities":["text"]},
               "pricing":{"prompt":"0","completion":"0"}},
            ]}).encode()
            self.send_response(200); self.send_header('Content-Type','application/json')
            self.send_header('Content-Length', str(len(body))); self.end_headers()
            self.wfile.write(body); return
        body = b'{"object":"list","data":[{"id":"mock-1","object":"model"}]}'
        self.send_response(200); self.send_header('Content-Type','application/json')
        self.send_header('Content-Length', str(len(body))); self.end_headers()
        self.wfile.write(body)
    def do_POST(self):
        self.rfile.read(int(self.headers.get('Content-Length', 0)))
        def chunk(delta, finish=None, usage=None):
            payload = {"id":"c1","object":"chat.completion.chunk",
              "created":1,"model":"mock-1","choices":[{"index":0,"delta":delta,
              "finish_reason":finish}]}
            if usage: payload["usage"] = usage
            return 'data: ' + json.dumps(payload) + '\n\n'
        self.send_response(200); self.send_header('Content-Type','text/event-stream')
        self.end_headers()
        self.wfile.write(chunk({"role":"assistant","content":"hello from mock"}).encode())
        self.wfile.write(chunk({}, "stop",
            {"prompt_tokens":100000,"completion_tokens":10000,
             "total_tokens":110000}).encode())
        self.wfile.write(b'data: [DONE]\n\n')

server = HTTPServer(('127.0.0.1', 0), Mock); port = server.server_address[1]
threading.Thread(target=server.serve_forever, daemon=True).start()
home = tempfile.mkdtemp(prefix="tokprice-home-"); proj = tempfile.mkdtemp(prefix="tokprice-proj-")
cfgdir = os.path.join(home, ".config", "opencode"); os.makedirs(cfgdir)
with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
    json.dump({"model":"mock/mock-1","provider":{"mock":{
      "npm":"@ai-sdk/openai-compatible","name":"Mock",
      "options":{"baseURL":f"http://127.0.0.1:{port}/v1","apiKey":"test"},
      "models":{"mock-1":{"name":"mock-1","limit":{"context":200000,"output":32000}}}}}}, f)
subprocess.run(["git","init","-q",proj], check=False)
env = dict(os.environ, OPENCODE_OPENROUTER_MODELS_URL=f"http://127.0.0.1:{port}/or-models", HOME=home, TERM="xterm-256color", OPENCODE_CONFIG_DIR=cfgdir,
  XDG_CONFIG_HOME=os.path.join(home,".config"), XDG_DATA_HOME=os.path.join(home,".local","share"),
  XDG_CACHE_HOME=os.path.join(home,".cache"), XDG_STATE_HOME=os.path.join(home,".local","state"))

class Tui:
    def __init__(self):
        self.master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 160, 0, 0))
        self.proc = subprocess.Popen([MAIN], cwd=proj, env=env,
                                     stdin=slave, stdout=slave, stderr=slave)
        os.close(slave); self.screen = b""
    def pump(self, sec):
        end = time.time() + sec
        while time.time() < end:
            r,_,_ = select.select([self.master],[],[],0.2)
            if r:
                try: chunk = os.read(self.master, 65536)
                except OSError: break
                if not chunk: break
                self.screen += chunk
    def plain(self):
        t = self.screen.decode("utf-8","replace")
        t = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", t)
        return re.sub(r"\x1b\][^\x07]*\x07", "", t)
    def wait_for(self, needle, timeout=30):
        end = time.time() + timeout
        while time.time() < end:
            if needle in self.plain(): return True
            self.pump(0.5)
        return needle in self.plain()
    def click(self, x, y):
        os.write(self.master, f"\x1b[<0;{x+1};{y+1}M".encode()); self.pump(0.3)
        os.write(self.master, f"\x1b[<0;{x+1};{y+1}m".encode()); self.pump(0.9)
    def key(self, data, sec=0.9):
        os.write(self.master, data); self.pump(sec)
    def open_price_panel(self):
        # sidebar docked right; title text sits right of the
        # fold glyph. Scan rows until the panel opens (model
        # row clicks land in the same panel).
        for y in range(3, 35):
            self.click(140, y)
            if "Token prices" in self.plain():
                return True
        return False
    def kill(self):
        try: self.proc.kill()
        except Exception: pass

DOWN = b"\x1b[B"
tui = Tui()
try:
    tui.pump(6)
    tui.key(b"hello one\r", 1)
    check("chat reply", tui.wait_for("hello from mock", 25))
    check("token usage visible", tui.wait_for("Token usage", 15), tui.plain()[-2000:])
    tui.pump(2)
    check("cost starts $0.00", "Cost $0.00" in tui.plain(), tui.plain()[-2000:])
    check("click title opens price panel", tui.open_price_panel(), tui.plain()[-2000:])
    check("fetch row visible", tui.wait_for("Fetch OpenRouter prices", 10), tui.plain()[-2000:])
    # initial selection Input (2); down 9 to Fetch (11)
    for _ in range(9):
        tui.key(DOWN, 0.35)
    tui.key(b"\r", 2.5)
    check("apply row fetched count", tui.wait_for("Search 2 fetched models", 10), tui.plain()[-2000:])
    # still on Fetch row; down to Apply (12), open list, search claude
    tui.key(DOWN, 0.6)
    tui.key(b"\r", 1.5)
    check("apply list visible", tui.wait_for("anthropic/claude-test-4.5", 10), tui.plain()[-2000:])
    tui.key(b"claude", 1.2)
    tui.key(b"\r", 1.5)
    check("draft input from openrouter $3", tui.wait_for("Input $/M: 3", 10), tui.plain()[-2000:])
    check("draft output from openrouter $15", tui.wait_for("Output $/M: 15", 10), tui.plain()[-2000:])
    # back on Apply row (12); up to Input (2): 10 ups, hand-edit input to 10
    UP = b"\x1b[A"
    for _ in range(10):
        tui.key(UP, 0.35)
    tui.key(b"\r", 1.2)
    check("input prompt", tui.wait_for("Input price", 10), tui.plain()[-1500:])
    tui.key(b"10\r", 1.5)
    # Input row (2) down 11 to Save (13)
    for _ in range(11):
        tui.key(DOWN, 0.35)
    tui.key(b"\r", 2)
    check("saved toast", tui.wait_for("Token prices saved", 10), tui.plain()[-2000:])
    # 100k input * $10/M + 10k output * $15/M = $1.15
    check("sidebar cost recomputed $1.15", tui.wait_for("$1.15", 10), tui.plain()[-2000:])
    price_file = os.path.join(cfgdir, "token-prices.json")
    check("price file persisted", os.path.exists(price_file))
    if os.path.exists(price_file):
        data = json.load(open(price_file))
        models = data.get("models", {})
        entry = models.get("mock/mock-1", {})
        check("applied+edited price manual", entry.get("input") == 10
              and entry.get("output") == 15 and entry.get("currency") == "USD"
              and entry.get("source") == "manual", entry)
        fetched = models.get("anthropic/claude-test-4.5", {})
        check("fetched entry openrouter source", fetched.get("input") == 3
              and fetched.get("source") == "openrouter", fetched)
        check("free variant excluded", "openai/gpt-test:free" not in models, list(models))
    cache_file = os.path.join(cfgdir, "openrouter-prices.json")
    check("openrouter cache persisted", os.path.exists(cache_file))
finally:
    tui.kill()

print("FAILURES", failures if failures else "none")
sys.exit(1 if failures else 0)
