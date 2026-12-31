#!/usr/bin/env python3
"""Compaction summary copy glyph check (user 2026-12-31):
the summary under the Compaction divider ends with the same
copy glyph as an assistant answer; clicking it copies the
summary whole (OSC52) and flips to a check. Ordinary answer
copy still works. Mock upstream, real TUI in pty, 160x40."""
import base64, fcntl, json, os, pty, re, select, struct, subprocess
import sys, tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
SUMMARY = "## Objective\n- keep going\n- ship it"
failures = []

def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label +
          ((" :: " + str(detail)) if detail and not cond else ""))
    if not cond: failures.append(label)
    sys.stdout.flush()

class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        body = b'{"object":"list","data":[{"id":"mock-1","object":"model"}]}'
        self.send_response(200); self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body))); self.end_headers()
        self.wfile.write(body)
    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        text = raw.decode('utf-8', 'replace').lower()
        is_compact = ('you must summarize the conversation' in text
                      or 'update the existing checkpoint' in text)
        def chunk(delta, finish=None):
            return ('data: ' + json.dumps({
                "id": "c1", "object": "chat.completion.chunk", "created": 1,
                "model": "mock-1", "choices": [{"index": 0, "delta": delta,
                "finish_reason": finish}]}) + '\n\n').encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
        body = SUMMARY if is_compact else "hello from mock"
        self.wfile.write(chunk({"role": "assistant", "content": body}))
        self.wfile.write(chunk({}, "stop"))
        self.wfile.write(b'data: [DONE]\n\n'); self.wfile.flush()

server = HTTPServer(('127.0.0.1', 0), Mock); port = server.server_address[1]
threading.Thread(target=server.serve_forever, daemon=True).start()
home = tempfile.mkdtemp(prefix="compactcopy-home-")
proj = tempfile.mkdtemp(prefix="compactcopy-proj-")
cfgdir = os.path.join(home, ".config", "opencode"); os.makedirs(cfgdir)
with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
    json.dump({"model": "mock/mock-1", "provider": {"mock": {
        "npm": "@ai-sdk/openai-compatible", "name": "Mock",
        "options": {"baseURL": f"http://127.0.0.1:{port}/v1", "apiKey": "test"},
        "models": {"mock-1": {"name": "mock-1",
                              "limit": {"context": 200000, "output": 32000}}}}}}, f)
subprocess.run(["git", "init", "-q", proj], check=False)
env = dict(os.environ, HOME=home, TERM="xterm-256color",
           OPENCODE_CONFIG_DIR=cfgdir,
           XDG_CONFIG_HOME=os.path.join(home, ".config"),
           XDG_DATA_HOME=os.path.join(home, ".local", "share"),
           XDG_CACHE_HOME=os.path.join(home, ".cache"),
           XDG_STATE_HOME=os.path.join(home, ".local", "state"))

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
            r, _, _ = select.select([self.master], [], [], 0.2)
            if r:
                try: chunk = os.read(self.master, 65536)
                except OSError: break
                if not chunk: break
                self.screen += chunk
    def plain(self):
        t = self.screen.decode("utf-8", "replace")
        t = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", t)
        return re.sub(r"\x1b\][^\x07]*\x07", "", t)
    def wait_for(self, needle, timeout=30):
        end = time.time() + timeout
        while time.time() < end:
            if needle in self.plain(): return True
            self.pump(0.5)
        return needle in self.plain()
    def click(self, x, y):
        os.write(self.master, f"\x1b[<0;{x+1};{y+1}M".encode()); self.pump(0.25)
        os.write(self.master, f"\x1b[<0;{x+1};{y+1}m".encode()); self.pump(0.7)
    def key(self, data, sec=0.9):
        os.write(self.master, data); self.pump(sec)
    def osc52_texts(self):
        out = []
        for m in re.finditer(rb"\x1b\]52;[^;]*;([A-Za-z0-9+/=]+)(?:\x07|\x1b\\)",
                             self.screen):
            try: out.append(base64.b64decode(m.group(1)).decode())
            except Exception: pass
        return out
    def click_glyph_until(self, want):
        # summary copy row is "   <glyph> ..." inside the
        # transcript's 2-cell pad, so the glyph cell is x=5
        # (hit tolerance is +-1); scan rows bottom-up until
        # OSC52 carries [want]
        for y in range(36, -1, -1):
            self.click(5, y)
            if want in self.osc52_texts():
                return True
        return want in self.osc52_texts()
    def kill(self):
        try: self.proc.kill()
        except Exception: pass

tui = Tui()
try:
    tui.pump(6)
    tui.key(b"hello one\r", 1)
    check("chat reply", tui.wait_for("hello from mock", 25))
    tui.pump(2)
    # ordinary answer copy is covered by test_copyic; here the
    # compaction summary glyph is the pty subject
    tui.key(b"/compact\r", 1)
    check("compaction summary rendered", tui.wait_for("ship it", 30),
          tui.plain()[-2000:])
    tui.pump(2)
    check("summary copy glyph copies summary whole",
          tui.click_glyph_until(SUMMARY), tui.osc52_texts())
    check("glyph flips to check", tui.wait_for("\u2713", 5))
finally:
    tui.kill()

if failures:
    print("COMPACTION COPY CHECK FAIL", failures); sys.exit(1)
print("COMPACTION COPY CHECK OK")
