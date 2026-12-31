#!/usr/bin/env python3
"""Sidebar lock reflow check (user 2026-12-31): locking the sidebar
must dock it and reflow the transcript to the narrower content
width (lines clipped at the sidebar edge before), unlock/resize
reflow back. Mock provider, real TUI in pty, 200x40 -> 160x40."""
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

LONG = " ".join(f"word{i:02d}" for i in range(60)) + " TAILWORD"

class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        body = b'{"object":"list","data":[{"id":"mock-1","object":"model"}]}'
        self.send_response(200); self.send_header('Content-Type','application/json')
        self.send_header('Content-Length', str(len(body))); self.end_headers()
        self.wfile.write(body)
    def do_POST(self):
        self.rfile.read(int(self.headers.get('Content-Length', 0)))
        def chunk(delta, finish=None):
            return ('data: ' + json.dumps({"id":"c1","object":"chat.completion.chunk",
              "created":1,"model":"mock-1","choices":[{"index":0,"delta":delta,
              "finish_reason":finish}]}) + '\n\n')
        self.send_response(200)
        self.send_header('Content-Type','text/event-stream'); self.end_headers()
        self.wfile.write(chunk({"role":"assistant","content":LONG}).encode())
        self.wfile.write(chunk({}, "stop").encode()); self.wfile.write(b'data: [DONE]\n\n')

server = HTTPServer(('127.0.0.1', 0), Mock); port = server.server_address[1]
threading.Thread(target=server.serve_forever, daemon=True).start()
home = tempfile.mkdtemp(prefix="sbreflow-home-"); proj = tempfile.mkdtemp(prefix="sbreflow-proj-")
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
master, slave = pty.openpty()
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 200, 0, 0))
proc = subprocess.Popen([MAIN], cwd=proj, env=env, stdin=slave, stdout=slave, stderr=slave)
os.close(slave); screen = b""
def pump(sec):
    global screen
    end = time.time() + sec
    while time.time() < end:
        r,_,_ = select.select([master],[],[],0.2)
        if r:
            try: chunk = os.read(master, 65536)
            except OSError: break
            if not chunk: break
            screen += chunk
def plain(buf=None):
    t = (screen if buf is None else buf).decode("utf-8","replace")
    t = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", t)
    return re.sub(r"\x1b\][^\x07]*\x07", "", t)
def wait_for(needle, timeout=30):
    end = time.time() + timeout
    while time.time() < end:
        if needle in plain(): return True
        pump(0.5)
    return needle in plain()
def click(x, y):
    os.write(master, f"\x1b[<0;{x+1};{y+1}M".encode()); pump(0.4)
    os.write(master, f"\x1b[<0;{x+1};{y+1}m".encode()); pump(1.2)

try:
    pump(6)
    os.write(master, b"hello one\r")
    check("long reply tail visible docked", wait_for("TAILWORD", 25))
    pump(3)
    check("lock row visible", wait_for("Lock sidebar", 10), plain()[-1500:])
    locked = False
    for y in range(1, 10):
        for x in (190, 175, 163):
            click(x, y)
            if "Sidebar locked" in plain():
                locked = True; break
        if locked: break
    check("click lock row locks", locked, plain()[-1500:])
    # resize narrower: transcript must reflow, tail repainted
    mark = len(screen)
    fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 160, 0, 0))
    os.kill(proc.pid, 28)
    pump(3)
    check("locked sidebar stays after resize", "Sidebar locked" in plain())
    check("tail repainted after resize reflow", "TAILWORD" in plain(screen[mark:]),
          plain(screen[mark:])[-1500:])
    # unlock click (sidebar now at x>=118)
    mark = len(screen)
    unlocked = False
    for y in range(1, 10):
        for x in (150, 135, 123):
            click(x, y)
            if "Sidebar unlocked" in plain(screen[mark:]):
                unlocked = True; break
        if unlocked: break
    check("click lock row unlocks", unlocked, plain()[-1500:])
    found = []
    for root, _, files in os.walk(home):
        if "layout.json" in files:
            found.append(open(os.path.join(root,"layout.json")).read())
    check("sidebarLocked persisted false after unlock",
          any("sidebarLocked" in f and "false" in f for f in found), found)
finally:
    proc.kill()
print("FAILURES", failures if failures else "none")
sys.exit(1 if failures else 0)
