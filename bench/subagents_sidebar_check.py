#!/usr/bin/env python3
"""Sidebar Subagents activity check (user 2027-01-01): while a
subagent runs, the sidebar shows a foldable Subagents section
(spinner animating, name/status/elapsed/current tool); header
click folds, row click enters the child session; on settle a
check lingers briefly, then the section hides at zero.
Mock provider, real TUI in pty, 160x45."""
import fcntl, json, os, pty, re, select, struct, subprocess, sys
import tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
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
        self.send_response(200); self.send_header('Content-Type','application/json')
        self.send_header('Content-Length', str(len(body))); self.end_headers()
        self.wfile.write(body)
    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        text = raw.decode('utf-8', 'replace')
        def chunk(delta, finish=None):
            return ("data: " + json.dumps({
                "id": "c1", "object": "chat.completion.chunk", "created": 1,
                "model": "mock-1", "choices": [{"index": 0, "delta": delta,
                "finish_reason": finish}]}) + "\n\n").encode()
        def tool(name, args):
            self.wfile.write(chunk({"role": "assistant", "tool_calls": [
                {"index": 0, "id": "call_1", "type": "function",
                 "function": {"name": name, "arguments": ""}}]}))
            self.wfile.write(chunk({"tool_calls": [
                {"index": 0, "function": {"arguments": json.dumps(args)}}]}))
            self.wfile.write(chunk({}, "tool_calls"))
        def say(content):
            self.wfile.write(chunk({"role": "assistant", "content": content}))
            self.wfile.write(chunk({}, "stop"))
        self.send_response(200)
        self.send_header('Content-Type','text/event-stream')
        self.end_headers()
        try:
            if "Reply with only the title" in text:
                say("sidebar check")
            elif "CHILD_TASK_XYZ" in text and "PARENT_TASK_XYZ" not in text:
                if "CHILD_SLEPT" in text:
                    say("CHILD_DONE_XYZ")
                else:
                    tool("shell", {"command": "sleep 25; echo CHILD_SLEPT"})
            elif "PARENT_TASK_XYZ" in text:
                if "CHILD_DONE_XYZ" in text:
                    say("PARENT_GOT_CHILD")
                elif "subagent is working" in text:
                    say("PARENT_WAITING")
                else:
                    tool("subagent", {
                        "agent": "general", "description": "slow child",
                        "model": "mock/mock-1",
                        "prompt": "CHILD_TASK_XYZ run the slow thing"})
            else:
                say("OTHER")
            self.wfile.write(b"data: [DONE]\n\n"); self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

server = ThreadingHTTPServer(('127.0.0.1', 0), Mock); port = server.server_address[1]
threading.Thread(target=server.serve_forever, daemon=True).start()
home = tempfile.mkdtemp(prefix="subsb-home-"); proj = tempfile.mkdtemp(prefix="subsb-proj-")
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
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
        self.proc = subprocess.Popen([MAIN], cwd=proj, env=env,
                                     stdin=slave, stdout=slave, stderr=slave)
        os.close(slave); self.screen = b""
    def pump(self, sec):
        end = time.time() + sec
        while time.time() < end:
            r,_,_ = select.select([self.master],[],[],0.1)
            if r:
                try: chunk = os.read(self.master, 65536)
                except OSError: break
                if not chunk: break
                self.screen += chunk
    def plain(self, tail=None):
        t = self.screen.decode("utf-8","replace")
        t = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", t)
        t = re.sub(r"\x1b\][^\x07]*\x07", "", t)
        return t[-tail:] if tail else t
    def wait_for(self, needle, timeout=30):
        end = time.time() + timeout
        while time.time() < end:
            if needle in self.plain(): return True
            self.pump(0.4)
        return needle in self.plain()
    def click(self, x, y, sec=0.7):
        os.write(self.master, f"\x1b[<0;{x+1};{y+1}M".encode()); self.pump(0.15)
        os.write(self.master, f"\x1b[<0;{x+1};{y+1}m".encode()); self.pump(sec)
    def key(self, data, sec=0.9):
        os.write(self.master, data); self.pump(sec)
    def kill(self):
        try: self.proc.kill()
        except Exception: pass

SPINNERS = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
tui = Tui()
try:
    tui.pump(6)
    check("no Subagents section at zero activity",
          "Subagents" not in tui.plain(6000), tui.plain(1500))
    tui.key(b"PARENT_TASK_XYZ delegate please", 1.5)
    tui.key(b"\r", 1)
    check("section appears while child runs",
          tui.wait_for("Subagents", 25), tui.plain(2000))
    check("active count shown", "(1 active)" in tui.plain(8000),
          tui.plain(2000))
    check("child label shown", "slow child" in tui.plain(8000),
          tui.plain(2000))
    # spinner animates: distinct braille frames over ~1.5s of output
    mark = len(tui.screen); tui.pump(3.0)
    frames = {c for c in tui.screen[mark:].decode("utf-8","replace")
              if c in SPINNERS}
    check("spinner animates", len(frames) >= 3, frames)
    tui.pump(2)
    check("current tool shown", "shell" in tui.plain(12000),
          tui.plain(2000))
    # fold via header click scan (sidebar docked right, x~122)
    mark = len(tui.screen)
    tui.click(122, 5, 0.8)
    seg = tui.screen[mark:].decode("utf-8", "replace")
    folded = "▶" in seg
    check("header click folds", folded, tui.plain(1500))
    # unfold again
    mark = len(tui.screen)
    tui.click(122, 5, 0.8)
    seg = tui.screen[mark:].decode("utf-8", "replace")
    unfolded = "▼" in seg and "slow child" in seg
    check("header click unfolds", unfolded, tui.plain(1500))
    seg_plain = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", seg)
    elapsed = [int(x) for x in re.findall(r"slow child · (\d+)s", seg_plain)]
    check("elapsed advances", bool(elapsed) and max(elapsed) >= 2, elapsed)
    # row click enters child session: scan rows under the header
    tui.click(126, 6, 0.9)
    tail = tui.plain(8000)
    entered = "CHILD_TASK_XYZ" in tail
    check("row click enters child session", entered, tui.plain(2000))
    # settle: check lingers, then section hides at zero
    check("child completes", tui.wait_for("CHILD_DONE_XYZ", 30),
          tui.plain(2000))
    tui.key(b"\x1b", 0.6)
    tui.pump(6)
    tail = tui.plain(6000)
    check("section hides after done linger",
          "▼ Subagents" not in tail and "▶ Subagents" not in tail,
          tui.plain(2000))
finally:
    tui.kill()

print("FAILURES:", failures if failures else "none")
sys.exit(1 if failures else 0)
