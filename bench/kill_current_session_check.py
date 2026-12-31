#!/usr/bin/env python3
"""Kill-current-session (user 2026-12-31): terminal A drives a
long turn, terminal B reopened the same session and cannot
continue (double-esc ineffective). B /kill-currentsession stops
A's drive, B can send again, history intact; a second kill with
no foreign owner says nothing to kill.

Usage: kill_current_session_check.py <occ-binary>
"""
import fcntl, json, os, pty, re, select, signal, socket, sqlite3
import struct, subprocess, sys, tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

SUMMARY_CALLS = []
LOCK = threading.Lock()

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
        try:
            if is_compact:
                with LOCK: SUMMARY_CALLS.append(time.time())
                # slow summary: both terminals get to press /compact
                time.sleep(1)
                body = "## Objective\n- ship it\n## Next Move\n1. continue"
                self.wfile.write(chunk({"role": "assistant", "content": body}))
            elif 'slowturn' in text:
                time.sleep(25)
                self.wfile.write(chunk({"role": "assistant",
                                        "content": "SLOWANSWER"}))
            else:
                self.wfile.write(chunk({"role": "assistant",
                                        "content": "ANSWER " + "x" * 4000}))
            self.wfile.write(chunk({}, "stop"))
            self.wfile.write(b'data: [DONE]\n\n'); self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

ANSI = re.compile(rb'\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07|\x1b[()][0-9A-B]')
def clean(buf): return ANSI.sub(b' ', buf).decode('utf-8', 'replace')

class Term:
    def __init__(self, occ, proj, env, args=()):
        self.master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
        self.proc = subprocess.Popen([occ, *args], cwd=proj, env=env,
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
    def wait_for(self, marker, seconds=25):
        end = time.time() + seconds
        while time.time() < end:
            if marker in clean(self.buf): return True
            self.drain(0.2)
        return marker in clean(self.buf)
    def send(self, text):
        os.write(self.master, text.encode()); self.drain(0.6)
        os.write(self.master, b"\r"); self.drain(0.4)
    def kill(self):
        try: self.proc.kill()
        except Exception: pass

def free_port():
    s = socket.socket(); s.bind(('127.0.0.1', 0))
    port = s.getsockname()[1]; s.close(); return port

def answering(port):
    try:
        with socket.create_connection(('127.0.0.1', port), 1) as s:
            s.sendall(b"GET / HTTP/1.0\r\n\r\n"); return len(s.recv(64)) > 0
    except OSError:
        return False

def main():
    occ = os.path.abspath(sys.argv[1])
    server = HTTPServer(('127.0.0.1', 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix='killcs-')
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
    a = Term(occ, proj, env); a.drain(4)
    a.send("turn0 hello")
    assert a.wait_for("ANSWER"), "no answer in terminal A"
    # A starts a long turn and keeps the claim
    a.send("slowturn please"); a.drain(3)
    b = Term(occ, proj, env, args=('--continue',)); b.drain(4)
    b.drain(3)
    b.buf = b""
    b.send("/kill-currentsession")
    ok = b.wait_for("continue here", 20)
    if not ok:
        # autocomplete may have eaten the first Enter
        os.write(b.master, b"\r"); b.drain(1)
        ok = b.wait_for("continue here", 20)
    print("kill toast seen:", ok)
    assert ok, clean(b.buf)[-2000:]
    # B can drive the session now
    b.buf = b""; b.send("after kill hello")
    assert b.wait_for("ANSWER", 25), "B could not continue after kill"
    # second kill: no foreign owner
    b.drain(15)
    b.buf = b""; b.send("/kill-currentsession")
    if not b.wait_for("nothing", 10):
        os.write(b.master, b"\r"); b.drain(1)
    ok = b.wait_for("nothing", 15)
    print("second kill toast seen:", ok,
          [w for w in ("nothing", "driving") if w in clean(b.buf)])
    assert ok, clean(b.buf)[-2000:]
    print("no-foreign toast ok")
    a.kill(); b.kill()
    print("KILL CURRENT SESSION CHECK OK")

if __name__ == '__main__':
    main()
