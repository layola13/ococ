#!/usr/bin/env python3
"""Spinner frame-cadence check: pty drive of the real TUI against a
local mock provider, three scenarios (streaming long markdown,
tool executing, silent thinking after a long transcript).
Measures pty write-burst intervals while the knight-rider /
running-part spinner should advance every 40ms.
Usage: spinner_frame_check.py <occ-binary> [--assert]
"""
import json, os, pty, re, select, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

MODE = {"kind": "wait"}

class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        body = b'{"object":"list","data":[{"id":"mock-1","object":"model"}]}'
        self.send_response(200); self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body))); self.end_headers()
        self.wfile.write(body)
    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        try: req = json.loads(raw)
        except Exception: req = {}
        msgs = req.get('messages', [])
        last_tool = bool(msgs) and msgs[-1].get('role') == 'tool'
        user = next((m.get('content', '') for m in reversed(msgs)
                     if m.get('role') == 'user'), '')
        if isinstance(user, list):
            user = ' '.join(str(p.get('text', '')) for p in user if isinstance(p, dict))
        def chunk(delta, finish=None):
            return ('data: ' + json.dumps({
                "id": "c1", "object": "chat.completion.chunk", "created": 1,
                "model": "mock-1", "choices": [{"index": 0, "delta": delta,
                "finish_reason": finish}]}) + '\n\n').encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
        kind = MODE["kind"]
        try:
            if last_tool:
                self.wfile.write(chunk({"role": "assistant", "content": "DONE-OK"}))
                self.wfile.write(chunk({}, "stop"))
            elif kind == "tool":
                cmd = ("for i in $(seq 1 600); do echo flood-line-$i; "
                       "sleep 0.01; done" if "flood" in user
                       else "sleep 6; echo slept")
                args = json.dumps({"command": cmd})
                self.wfile.write(chunk({"role": "assistant", "tool_calls": [
                    {"index": 0, "id": "call_1", "type": "function",
                     "function": {"name": "shell", "arguments": ""}}]}))
                self.wfile.write(chunk({"tool_calls": [
                    {"index": 0, "function": {"arguments": args}}]}))
                self.wfile.write(chunk({}, "tool_calls"))
            elif kind == "stream":
                self.wfile.write(chunk({"role": "assistant", "content": "# Title\n"}))
                for i in range(300):
                    self.wfile.write(chunk({"content":
                        f"line {i} with **bold** and `code` and a [link](http://127.0.0.1) plus text text text\n"}))
                    self.wfile.flush(); time.sleep(0.02)
                self.wfile.write(chunk({}, "stop"))
            elif kind == "long":
                big = "\n".join(f"history line {i} **b** `c` text text text text"
                                for i in range(4000))
                self.wfile.write(chunk({"role": "assistant", "content": big}))
                self.wfile.write(chunk({}, "stop"))
            else:  # wait: silent thinking
                time.sleep(6)
                self.wfile.write(chunk({"role": "assistant", "content": "DONE-OK"}))
                self.wfile.write(chunk({}, "stop"))
            self.wfile.write(b'data: [DONE]\n\n'); self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

def pct(vals, p):
    if not vals: return 0.0
    s = sorted(vals); return s[min(len(s) - 1, int(p * len(s)))]

def run_scenario(occ, env, proj, prompt, dur=7.0):
    master, slave = pty.openpty()
    import fcntl, termios, struct
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
    proc = subprocess.Popen([occ], cwd=proj, env=env, stdin=slave,
                            stdout=slave, stderr=slave, close_fds=True)
    os.close(slave)
    buf = b""; stamps = []
    def drain(seconds, collect=False):
        nonlocal buf
        end = time.time() + seconds
        while time.time() < end:
            r, _, _ = select.select([master], [], [], 0.05)
            if r:
                try: data = os.read(master, 65536)
                except OSError: break
                if not data: break
                buf += data
                if collect: stamps.append(time.time())
    drain(4)
    os.write(master, prompt.encode() + b"\r")
    drain(0.8)  # let turn start
    stamps.clear()
    t0 = time.time()
    drain(dur, collect=True)
    os.write(master, b"\x03")
    drain(1)
    try: proc.terminate()
    except Exception: pass
    os.close(master)
    iv = [(b - a) * 1000 for a, b in zip(stamps, stamps[1:])]
    return iv, len(stamps), buf

def main():
    occ = os.path.abspath(sys.argv[1])
    do_assert = "--assert" in sys.argv
    server = HTTPServer(('127.0.0.1', 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix='spin-')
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
    subprocess.run(['git', 'init', '-q', proj], check=False)
    env = dict(os.environ, HOME=home, TERM='xterm-256color',
               OPENCODE_CONFIG_DIR=cfgdir,
               XDG_CONFIG_HOME=os.path.join(home, '.config'),
               XDG_DATA_HOME=os.path.join(home, '.local', 'share'),
               XDG_CACHE_HOME=os.path.join(home, '.cache'),
               XDG_STATE_HOME=os.path.join(home, '.local', 'state'))
    results = {}
    for name, kind, prompt in [("stream", "stream", "go stream"),
                               ("tool", "tool", "go tool"),
                               ("flood", "tool", "go flood"),
                               ("wait", "wait", "go wait")]:
        MODE["kind"] = kind
        iv, n, _ = run_scenario(occ, env, proj, prompt)
        results[name] = (iv, n)
        print(f"{name}: writes={n} interval_ms p50={pct(iv,0.5):.0f} "
              f"p95={pct(iv,0.95):.0f} max={max(iv) if iv else 0:.0f}")
    if do_assert:
        # YOYO beat is 40ms; p95 must stay within 1.5x beat even
        # under streaming / tool-output load
        bad = [k for k, (iv, n) in results.items()
               if pct(iv, 0.95) > 60 or n < 60]
        if bad:
            print("FAIL spinner cadence:", bad); sys.exit(1)
        print("PASS spinner cadence")

if __name__ == '__main__':
    main()
