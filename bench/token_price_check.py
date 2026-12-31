#!/usr/bin/env python3
"""Token price settings check (user 2026-12-31): click the
sidebar Token usage title, set input/output prices per
million tokens, save, Cost recomputes in the chosen
currency, and the price persists across restart.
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
env = dict(os.environ, HOME=home, TERM="xterm-256color", OPENCODE_CONFIG_DIR=cfgdir,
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
    # initial selection is the Input row; set input 10/M
    tui.key(b"\r", 1.2)
    check("input prompt", tui.wait_for("Input price", 10), tui.plain()[-1500:])
    tui.key(b"10\r", 1.5)
    # back on Input row; down to Output, set 20/M
    tui.key(DOWN, 0.6)
    tui.key(b"\r", 1.2)
    check("output prompt", tui.wait_for("Output price", 10), tui.plain()[-1500:])
    tui.key(b"20\r", 1.5)
    # Output row (3) down to Save (13; Fetch/Apply rows added)
    for _ in range(10):
        tui.key(DOWN, 0.35)
    tui.key(b"\r", 2)
    check("saved toast", tui.wait_for("Token prices saved", 10), tui.plain()[-2000:])
    # 100k input * 10/M + 10k output * 20/M = ¥1.20
    check("sidebar cost recomputed ¥1.20",
          tui.wait_for("¥1.20", 10), tui.plain()[-2000:])
    price_file = os.path.join(cfgdir, "token-prices.json")
    check("price file persisted", os.path.exists(price_file))
    if os.path.exists(price_file):
        data = json.load(open(price_file))
        entry = data.get("models", {}).get("mock/mock-1", {})
        check("persisted rates", entry.get("input") == 10 and entry.get("output") == 20
              and entry.get("currency") == "CNY", entry)
finally:
    tui.kill()

# restart: price still there, panel prefills it
tui = Tui()
try:
    tui.pump(6)
    tui.key(b"hello again\r", 1)
    check("restart chat reply", tui.wait_for("hello from mock", 25))
    check("restart cost ¥1.20", tui.wait_for("¥1.20", 15), tui.plain()[-2000:])
    check("restart panel opens", tui.open_price_panel(), tui.plain()[-2000:])
    check("restart input prefilled 10",
          tui.wait_for("Input ¥/M: 10", 10), tui.plain()[-2000:])
    tui.key(b"\x1b", 1.5)  # esc discards, no save
finally:
    tui.kill()

print("FAILURES", failures if failures else "none")
sys.exit(1 if failures else 0)
