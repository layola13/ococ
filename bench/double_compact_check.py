#!/usr/bin/env python3
"""Double-compaction field bug (2026-12-31): tab switch + new
terminal on the same session produced 2, then 3, Compaction
dividers, and a backend kept executing after all terminals
closed.

Checks, against a mock upstream counting summary calls:
1. Two TUIs on one session both /compact concurrently ->
   exactly one summary call, one compaction message in DB.
2. After it lands, sending "continue" triggers no second
   summary (anti-loop breaker).
3. Managed serve (OCOC_SERVE_PARENT_PID set, as cxu-web
   spawns it) exits when the parent terminal dies.
4. Explicit serve (no env) stays resident, stoppable by TERM.

Usage: double_compact_check.py <occ-binary>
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
                time.sleep(4)
                body = "## Objective\n- ship it\n## Next Move\n1. continue"
                self.wfile.write(chunk({"role": "assistant", "content": body}))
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
    scratch = tempfile.mkdtemp(prefix='doublecompact-')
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
    for i in range(3):
        a.send(f"turn{i} hello")
        assert a.wait_for("ANSWER"), "no answer in terminal A"
    b = Term(occ, proj, env, args=('--continue',)); b.drain(4)
    # both terminals compact the same session concurrently
    a.send("/compact"); time.sleep(1); b.send("/compact")
    deadline = time.time() + 30
    while time.time() < deadline and len(SUMMARY_CALLS) < 1:
        a.drain(0.3); b.drain(0.3)
    time.sleep(8); a.drain(1); b.drain(1)
    print("summary calls after dual /compact:", len(SUMMARY_CALLS))
    assert len(SUMMARY_CALLS) == 1, SUMMARY_CALLS
    # continue must not re-trigger compaction
    a.buf = b""; a.send("continue")
    a.wait_for("ANSWER", 25); time.sleep(3)
    print("summary calls after continue:", len(SUMMARY_CALLS))
    assert len(SUMMARY_CALLS) == 1, SUMMARY_CALLS
    a.kill(); b.kill()
    # DB: exactly one compaction message
    dbs = []
    for root, _, files in os.walk(home):
        dbs += [os.path.join(root, f) for f in files if f.endswith('.db')]
    stamps = set()
    for db in dbs:
        try:
            con = sqlite3.connect(f'file:{db}?mode=ro', uri=True)
            tables = [r[0] for r in con.execute(
                "select name from sqlite_master where type='table'")]
            for t in tables:
                cols = [r[1] for r in con.execute(f"pragma table_info({t})")]
                for c in cols:
                    for (v,) in con.execute(f'select "{c}" from "{t}"'):
                        if v and isinstance(v, str):
                            stamps.update(re.findall(
                                r'"completedAt":\s*(\d+)', v))
            con.close()
        except Exception as e:
            print("db scan", db, e)
    print("distinct completed compactions in DB:", len(stamps))
    assert len(stamps) == 1, stamps

    # managed serve dies with its parent terminal
    parent = subprocess.Popen(['sleep', '60'])
    sport = free_port()
    menv = dict(env, OCOC_SERVE_PARENT_PID=str(parent.pid))
    managed = subprocess.Popen([occ, 'serve', '--port', str(sport)],
                               cwd=proj, env=menv,
                               stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL)
    for _ in range(50):
        if answering(sport): break
        time.sleep(0.2)
    assert answering(sport), "managed serve never answered"
    parent.kill(); parent.wait()
    try:
        managed.wait(timeout=8); print("managed serve exited with parent")
    except subprocess.TimeoutExpired:
        managed.kill(); raise AssertionError("managed serve orphaned")

    # explicit serve stays resident until TERM
    sport2 = free_port()
    explicit = subprocess.Popen([occ, 'serve', '--port', str(sport2)],
                                cwd=proj, env=env,
                                stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL)
    for _ in range(50):
        if answering(sport2): break
        time.sleep(0.2)
    assert answering(sport2), "explicit serve never answered"
    time.sleep(2)
    assert explicit.poll() is None and answering(sport2)
    explicit.send_signal(signal.SIGTERM); explicit.wait(timeout=8)
    print("explicit serve resident + TERM stop ok")
    print("DOUBLE COMPACT CHECK OK")

if __name__ == '__main__':
    main()
