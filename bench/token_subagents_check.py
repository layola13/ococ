#!/usr/bin/env python3
"""Token usage Subagents detail check (user 2027-01-01):
after a subagent settles, sidebar Token usage shows a
foldable Subagents section under Models with per-agent
In/Out/Cache/Cache rate/Steps, and own + rows = Family.
Mock provider with usage, real TUI in pty, 160x45."""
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
        def chunk(delta, finish=None, usage=None):
            payload = {
                "id": "c1", "object": "chat.completion.chunk", "created": 1,
                "model": "mock-1", "choices": [{"index": 0, "delta": delta,
                "finish_reason": finish}]}
            if usage: payload["usage"] = usage
            return ("data: " + json.dumps(payload) + "\n\n").encode()
        def tool(name, args):
            self.wfile.write(chunk({"role": "assistant", "tool_calls": [
                {"index": 0, "id": "call_1", "type": "function",
                 "function": {"name": name, "arguments": ""}}]}))
            self.wfile.write(chunk({"tool_calls": [
                {"index": 0, "function": {"arguments": json.dumps(args)}}]}))
            self.wfile.write(chunk({}, "tool_calls",
                {"prompt_tokens":2000,"completion_tokens":100,
                 "total_tokens":2100}))
        def say(content, usage=None):
            self.wfile.write(chunk({"role": "assistant", "content": content}))
            self.wfile.write(chunk({}, "stop", usage or
                {"prompt_tokens":2000,"completion_tokens":200,
                 "total_tokens":2200}))
        self.send_response(200)
        self.send_header('Content-Type','text/event-stream')
        self.end_headers()
        try:
            if "Reply with only the title" in text:
                say("sidebar check")
            elif "CHILD_TASK_XYZ" in text and "PARENT_TASK_XYZ" not in text:
                say("CHILD_DONE_XYZ",
                    {"prompt_tokens":10000,"completion_tokens":1000,
                     "total_tokens":11000,
                     "prompt_tokens_details":{"cached_tokens":9000}})
            elif "PARENT_TASK_XYZ" in text:
                if "CHILD_DONE_XYZ" in text:
                    say("PARENT_GOT_CHILD")
                elif "subagent is working" in text:
                    say("PARENT_WAITING")
                else:
                    tool("subagent", {
                        "agent": "general", "description": "usage child",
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


tui = Tui()
try:
    tui.pump(6)
    tui.key(b"PARENT_TASK_XYZ delegate please", 1.5)
    tui.key(b"\r", 1)
    check("parent got child result",
          tui.wait_for("PARENT_GOT_CHILD", 30), tui.plain(2000))
    tui.pump(3)
    tail = tui.plain(30000)
    check("token usage visible", "Token usage" in tail, tui.plain(2000))
    check("own input 4,000 (2 parent steps)",
          "Input 4,000" in tail, tui.plain(3000))
    check("family cost row", "Family cost" in tail, tui.plain(3000))
    check("subagents detail header",
          "Subagents (1" in tail, tui.plain(3000))
    check("agent label", "usage child" in tail, tui.plain(3000))
    check("agent steps", "Steps 1" in tail, tui.plain(3000))
    check("agent in/out", "In 1,000" in tail and "Out 1,000" in tail,
          tui.plain(3000))
    check("agent cache rate 90", "Cache rate 90.0%" in tail,
          tui.plain(3000))
finally:
    tui.kill()

print("FAILURES:", failures if failures else "none")
sys.exit(1 if failures else 0)
