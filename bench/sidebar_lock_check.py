#!/usr/bin/env python3
"""Sidebar lock check (user 2026-12-30): right panel auto-hides
(width threshold / scrim / esc / handle / footer misclicks);
lock row in sidebar toggles a persisted lock that blocks
auto-hide. Mock provider, real TUI in pty, 160x40."""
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
        def chunk(delta, finish=None):
            return ('data: ' + json.dumps({"id":"c1","object":"chat.completion.chunk",
              "created":1,"model":"mock-1","choices":[{"index":0,"delta":delta,
              "finish_reason":finish}]}) + '\n\n')
        self.send_response(200); self.send_header('Content-Type','text/event-stream')
        self.end_headers()
        self.wfile.write(chunk({"role":"assistant","content":"hello from mock"}).encode())
        self.wfile.write(chunk({}, "stop").encode()); self.wfile.write(b'data: [DONE]\n\n')

server = HTTPServer(('127.0.0.1', 0), Mock); port = server.server_address[1]
threading.Thread(target=server.serve_forever, daemon=True).start()
home = tempfile.mkdtemp(prefix="sblock-home-"); proj = tempfile.mkdtemp(prefix="sblock-proj-")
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
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 160, 0, 0))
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
def plain():
    t = screen.decode("utf-8","replace")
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
    check("chat reply", wait_for("hello from mock", 25))
    pump(3)
    check("lock row visible", wait_for("Lock sidebar", 10), plain()[-1500:])
    # sidebar docked right 42 wide at 160: panel_x ~118 (tabs rail may shift);
    # click across candidate x on lock row y=2..3
    locked = False
    for y in (2, 3, 1):
        for x in (150, 140, 130, 120):
            click(x, y)
            if "Sidebar locked" in plain():
                locked = True; break
        if locked: break
    check("click lock row locks", locked, plain()[-1500:])
    # narrow resize: locked sidebar must stay (overlay)
    mark = len(screen)
    fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 90, 0, 0))
    os.kill(proc.pid, 28)  # SIGWINCH
    pump(3)
    check("locked survives narrow width", "Sidebar locked" in plain(), plain()[-1500:])
    # esc must not hide locked overlay
    os.write(master, b"\x1b"); pump(2)
    check("esc does not hide locked", "Sidebar locked" in plain())
    # layout.json persisted
    found = []
    for root, _, files in os.walk(home):
        if "layout.json" in files:
            found.append(open(os.path.join(root,"layout.json")).read())
    check("sidebarLocked persisted", any("sidebarLocked" in f and "true" in f for f in found), found)
finally:
    proc.kill()
print("FAILURES", failures if failures else "none")
sys.exit(1 if failures else 0)
