#!/usr/bin/env python3
"""Sidebar compaction history check (user 2026-12-31): last 3
completed compactions, newest first, title + time, in/out,
copy glyph copies title+time+summary, header folds, section
survives restart, hidden before any compaction.
Mock provider, real TUI in pty, 160x45."""
import base64, fcntl, json, os, pty, re, select, struct, subprocess, sys
import tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
failures = []
summaries = []

def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label +
          ((" :: " + str(detail)) if detail and not cond else ""))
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
        raw = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        text = raw.decode('utf-8', 'replace').lower()
        is_compact = ('you must summarize the conversation' in text
                      or 'update the existing checkpoint' in text)
        def chunk(delta, finish=None, usage=None):
            payload = {"id":"c1","object":"chat.completion.chunk","created":1,
              "model":"mock-1","choices":[{"index":0,"delta":delta,
              "finish_reason":finish}]}
            if usage: payload["usage"] = usage
            return 'data: ' + json.dumps(payload) + '\n\n'
        self.send_response(200); self.send_header('Content-Type','text/event-stream')
        self.end_headers()
        if is_compact:
            n = len(summaries) + 1; summaries.append(n)
            body = f"## Objective\n- summary number {n} end"
            usage = {"prompt_tokens": 100000 + n * 1000,
                     "completion_tokens": 1000 + n * 100,
                     "total_tokens": 101000 + n * 1100}
            self.wfile.write(chunk({"role":"assistant","content":body}).encode())
            self.wfile.write(chunk({}, "stop", usage).encode())
        else:
            usage = {"prompt_tokens": 5000, "completion_tokens": 500,
                     "total_tokens": 5500}
            self.wfile.write(chunk({"role":"assistant","content":"hello from mock"}).encode())
            self.wfile.write(chunk({}, "stop", usage).encode())
        self.wfile.write(b'data: [DONE]\n\n')

server = HTTPServer(('127.0.0.1', 0), Mock); port = server.server_address[1]
threading.Thread(target=server.serve_forever, daemon=True).start()
home = tempfile.mkdtemp(prefix="compsb-home-"); proj = tempfile.mkdtemp(prefix="compsb-proj-")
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
    def __init__(self, args=()):
        self.master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
        self.proc = subprocess.Popen([MAIN, *args], cwd=proj, env=env,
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
    def kill(self):
        try: self.proc.kill()
        except Exception: pass

tui = Tui()
try:
    tui.pump(6)
    tui.key(b"hello one\r", 1)
    check("chat reply", tui.wait_for("hello from mock", 25))
    tui.pump(2)
    check("no compaction section before compact",
          "▼ Compaction" not in tui.plain())
    for n in range(1, 5):
        tui.key(b"/compact\r", 1)
        ok = tui.wait_for(f"summary number {n} end", 30)
        check(f"compaction {n} landed", ok, tui.plain()[-1500:])
        tui.pump(2)
        if n < 4:
            tui.key(f"turn {n} again\r".encode(), 1)
            tui.wait_for("hello from mock", 25); tui.pump(2)
    check("4 summaries ran", len(summaries) == 4, summaries)
    # idle compaction completion refreshes the sidebar at
    # once: newest entry visible before any further turn
    tui.pump(3)
    check("idle compact refreshes sidebar immediately",
          "104.0K in" in tui.plain(), tui.plain()[-2000:])
    tui.key(b"after compact\r", 1)
    tui.wait_for("hello from mock", 25); tui.pump(3)
    plain = tui.plain()
    check("compaction section visible", "▼ Compaction" in plain, plain[-2000:])
    # in/out of newest (104K in) above older (103K, 102K); 101K dropped
    check("newest in/out", "104.0K in" in plain, plain[-2000:])
    check("second in/out", "103.0K in" in plain)
    check("third in/out", "102.0K in" in plain)
    check("oldest dropped from sidebar",
          plain.rfind("101.0K in") < plain.rfind("▼ Compaction"))
    # click copy glyph of newest entry: sidebar docked right
    # (42 wide of 160 -> x0=118, glyph at x0+2); scan rows
    before = len(tui.screen)
    copied = ""
    def click_fast(x, y):
        os.write(tui.master, f"\x1b[<0;{x+1};{y+1}M".encode()); tui.pump(0.15)
        os.write(tui.master, f"\x1b[<0;{x+1};{y+1}m".encode()); tui.pump(0.35)
    for x in (120, 121, 119, 122):
        for y in range(15, 44):
            click_fast(x, y)
            m = re.findall(rb"\x1b\]52;[^;]*;([A-Za-z0-9+/=]+)\x07",
                           tui.screen[before:])
            for b64 in m:
                try: copied = base64.b64decode(b64).decode("utf-8", "replace")
                except Exception: pass
            if "summary number 4" in copied:
                break
            tui.key(b"\x1b", 0.25)
        if "summary number 4" in copied:
            break
    check("copy glyph copies title+time+summary",
          "summary number 4 end" in copied and "· 20" in copied.split("\n")[0],
          copied[:200])
    check("check glyph after copy", "✓" in tui.plain()[-3000:])
    # fold via header click scan
    folded = False
    for y in range(3, 44):
        tui.click(122, y)
        if "▶ Compaction (3)" in tui.plain()[-4000:]:
            folded = True; break
    check("header folds with count", folded, tui.plain()[-1500:])
finally:
    tui.kill()

# restart: section + fold state persist from disk history
tui = Tui(args=("--continue",))
try:
    tui.pump(6)
    check("restart keeps compaction section",
          tui.wait_for("Compaction (3)", 20), tui.plain()[-2000:])
finally:
    tui.kill()

print("FAILURES:", failures if failures else "none")
sys.exit(1 if failures else 0)
