#!/usr/bin/env python3
"""Steer field bug (2026-12-31): steer feels like queue, always
waits. Mock upstream records every request body + time.

A. Long tool step (bash sleep 6): steer sent mid-tool must ride
   the NEXT model call (step boundary), i.e. request 2 contains
   the steer text and no third request is needed.
B. Long final-text stream (single step, 8s): original semantics
   promote steer only after that step settles; request 2 (next
   turn) contains it. Reported for latency comparison.
C. Queue (leader+return) during long tool: request 2 must NOT
   contain the queued text; it runs as its own turn after.

Usage: steer_check.py <occ-binary>
"""
import fcntl, json, os, pty, re, select, struct, subprocess, sys
import tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

REQS = []  # (time, body_text)
LOCK = threading.Lock()
MODE = {"kind": "tool"}

class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        body = b'{"object":"list","data":[{"id":"mock-1","object":"model"}]}'
        self.send_response(200); self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body))); self.end_headers()
        self.wfile.write(body)
    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        text = raw.decode('utf-8', 'replace')
        is_title = 'Reply with only the title' in text
        with LOCK:
            if not is_title:
                REQS.append((time.time(), text))
            n = len(REQS)
        def chunk(delta, finish=None):
            return ('data: ' + json.dumps({
                "id": "c1", "object": "chat.completion.chunk", "created": 1,
                "model": "mock-1", "choices": [{"index": 0, "delta": delta,
                "finish_reason": finish}]}) + '\n\n').encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
        try:
            if is_title or 'summarize the conversation' in text.lower():
                self.wfile.write(chunk({"role": "assistant", "content": "summary"}))
            elif n == 1 and MODE["kind"] == "tool":
                args = json.dumps({"command": "sleep 6; echo slept"})
                self.wfile.write(chunk({"role": "assistant", "tool_calls": [
                    {"index": 0, "id": "call_1", "type": "function",
                     "function": {"name": "shell", "arguments": ""}}]}))
                self.wfile.write(chunk({"tool_calls": [
                    {"index": 0, "function": {"arguments": args}}]}))
                self.wfile.write(chunk({}, "tool_calls"))
            elif n == 1 and MODE["kind"] == "stream":
                self.wfile.write(chunk({"role": "assistant", "content": "thinking "}))
                self.wfile.flush()
                for i in range(16):
                    time.sleep(0.5)
                    self.wfile.write(chunk({"content": f"word{i} "}))
                    self.wfile.flush()
                self.wfile.write(chunk({}, "stop"))
            else:
                marker = "SAWSTEER" if "STEERXYZ" in text else "NOSTEER"
                qmarker = "SAWQUEUE" if "QUEUEXYZ" in text else "NOQUEUE"
                self.wfile.write(chunk({"role": "assistant",
                                        "content": f"ANSWER{n} {marker} {qmarker}"}))
                self.wfile.write(chunk({}, "stop"))
            self.wfile.write(b'data: [DONE]\n\n'); self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

ANSI = re.compile(rb'\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07|\x1b[()][0-9A-B]')
def clean(buf): return ANSI.sub(b' ', buf).decode('utf-8', 'replace')

class Term:
    def __init__(self, occ, proj, env):
        self.master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
        self.proc = subprocess.Popen([occ], cwd=proj, env=env,
                                     stdin=slave, stdout=slave,
                                     stderr=slave, close_fds=True)
        os.close(slave); self.buf = b""
    def drain(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            r, _, _ = select.select([self.master], [], [], 0.02)
            if r:
                try: data = os.read(self.master, 65536)
                except OSError: break
                if not data: break
                self.buf += data
    def wait_for(self, marker, seconds=30):
        end = time.time() + seconds
        while time.time() < end:
            if marker in clean(self.buf): return True
            self.drain(0.2)
        return marker in clean(self.buf)
    def send(self, text, enter=b"\r"):
        os.write(self.master, text.encode()); self.drain(0.6)
        os.write(self.master, enter); self.drain(0.4)
    def kill(self):
        try: self.proc.kill()
        except Exception: pass

def run_scenario(occ, kind, second_text, leader=False):
    global REQS
    with LOCK: REQS = []
    MODE["kind"] = kind
    server = HTTPServer(('127.0.0.1', 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix='steer-')
    home = os.path.join(scratch, 'home'); proj = os.path.join(scratch, 'proj')
    cfgdir = os.path.join(home, '.config', 'opencode')
    os.makedirs(cfgdir); os.makedirs(proj)
    with open(os.path.join(cfgdir, 'opencode.json'), 'w') as f:
        json.dump({"model": "mock/mock-1",
                   "provider": {"mock": {"npm": "@ai-sdk/openai-compatible",
                       "name": "Mock",
                       "options": {"baseURL": f"http://127.0.0.1:{port}/v1",
                                   "apiKey": "test"},
                       "models": {"mock-1": {"name": "Mock 1", "limit":
                                   {"context": 200000, "output": 32000}}}}},
                   "permission": {"shell": "allow", "bash": "allow"}}, f)
    env = dict(os.environ, HOME=home, TERM='xterm-256color')
    term = Term(occ, proj, env)
    try:
        term.drain(3)
        t0 = time.time()
        term.send("do the long thing")
        # wait until request 1 landed, then 1.5s into tool/stream
        while time.time() - t0 < 15:
            with LOCK:
                if REQS: break
            term.drain(0.2)
        term.drain(1.5)
        t_steer = time.time()
        if leader:
            os.write(term.master, second_text.encode()); term.drain(0.6)
            os.write(term.master, b"\x18"); term.drain(0.4)  # leader ctrl+x
            os.write(term.master, b"\r"); term.drain(0.4)
        else:
            term.send(second_text)
        ok = term.wait_for("ANSWER", 40)
        term.drain(2)
        with LOCK: reqs = list(REQS)
        print(f"[{kind}{' queue' if leader else ' steer'}] answer_shown={ok} "
              f"requests={len(reqs)}")
        for i, (t, body) in enumerate(reqs):
            print(f"  req{i+1} t+{t-t0:.1f}s steer_in_body={'STEERXYZ' in body} "
                  f"queue_in_body={'QUEUEXYZ' in body} "
                  f"tool_result={'slept' in body}")
        print(f"  steer_sent t+{t_steer-t0:.1f}s")
        screen = clean(term.buf)
        for marker in ("SAWSTEER", "NOSTEER", "SAWQUEUE", "NOQUEUE",
                       "Pending steer", "queued",
                       "waiting for next step", "Steer injected"):
            if marker in screen:
                print(f"  screen contains {marker!r}")
        return reqs, screen
    finally:
        term.kill(); server.shutdown()

def main():
    occ = os.path.abspath(sys.argv[1])
    only = sys.argv[2] if len(sys.argv) > 2 else "all"
    failures = []
    if only in ("all", "tool"):
        reqs, screen = run_scenario(occ, "tool", "STEERXYZ change direction")
        if len(reqs) != 2 or "STEERXYZ" not in reqs[1][1]:
            failures.append("tool steer not in next model call")
        if "waiting for next step" not in screen:
            failures.append("pending steer waiting label missing")
        if "Steer injected" not in screen:
            failures.append("steer injected toast missing")
    if only in ("all", "stream"):
        reqs, screen = run_scenario(occ, "stream", "STEERXYZ change direction")
        if len(reqs) < 2 or "STEERXYZ" not in reqs[-1][1]:
            failures.append("stream steer never delivered")
    if only in ("all", "queue"):
        reqs, screen = run_scenario(occ, "tool", "QUEUEXYZ later please",
                                    leader=True)
        if len(reqs) >= 2 and "QUEUEXYZ" in reqs[1][1]:
            failures.append("queue leaked into next model call")
    if failures:
        print("STEER CHECK FAIL:", "; ".join(failures)); sys.exit(1)
    print("STEER CHECK OK")

if __name__ == "__main__":
    main()
