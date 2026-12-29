#!/usr/bin/env python3
"""Focus-out must not stop turn progress (user 2026-12-29: background
10 minutes, nothing done). Mock streams a numbered delta every
0.5s; after the turn starts we send CSI O (mode 1004 focus-out),
stop reading the pty for 12s (hidden terminal), then CSI I and
check the newest token is already on screen -- i.e. deltas were
consumed while unfocused, not queued behind paint/input.

Usage: focus_stream_check.py <occ-binary> [--assert]
"""
import json, os, pty, re, select, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SENT = []
CONN = [0]
class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        body = b'{"object":"list","data":[{"id":"mock-1","object":"model"}]}'
        self.send_response(200); self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body))); self.end_headers()
        self.wfile.write(body)
    def do_POST(self):
        self.rfile.read(int(self.headers.get('Content-Length', 0)))
        def chunk(delta, finish=None):
            return ('data: ' + json.dumps({
                "id": "c1", "object": "chat.completion.chunk", "created": 1,
                "model": "mock-1", "choices": [{"index": 0, "delta": delta,
                "finish_reason": finish}]}) + '\n\n').encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
        CONN[0] += 1
        conn = CONN[0]
        try:
            for i in range(80):
                SENT.append((conn, i))
                self.wfile.write(chunk({"role": "assistant",
                                        "content": f"TOK{i:03d} "}))
                self.wfile.flush()
                time.sleep(0.5)
            self.wfile.write(chunk({"content": "DONE-OK"}))
            self.wfile.write(chunk({}, "stop"))
            self.wfile.write(b'data: [DONE]\n\n'); self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

ANSI = re.compile(rb'\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07|\x1b[()][0-9A-B]')
def clean(buf):
    return ANSI.sub(b' ', buf).decode('utf-8', 'replace')

def main():
    occ = os.path.abspath(sys.argv[1])
    do_assert = "--assert" in sys.argv
    server = ThreadingHTTPServer(('127.0.0.1', 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix='focusstream-')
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
    master, slave = pty.openpty()
    import fcntl, termios, struct
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
    proc = subprocess.Popen([occ], cwd=proj, env=env, stdin=slave,
                            stdout=slave, stderr=slave, close_fds=True)
    os.close(slave)
    buf = b""
    def drain(seconds):
        nonlocal buf
        end = time.time() + seconds
        while time.time() < end:
            r, _, _ = select.select([master], [], [], 0.05)
            if r:
                try: data = os.read(master, 65536)
                except OSError: break
                if not data: break
                buf += data
    def wait_for(marker, seconds=10):
        end = time.time() + seconds
        while time.time() < end:
            if marker in clean(buf): return True
            drain(0.2)
        return marker in clean(buf)
    drain(4)
    os.write(master, b"go\r")
    if not wait_for("TOK002", 15):
        print("FAIL turn never streamed"); print(clean(buf)[-2000:]); sys.exit(2)
    sent_at_focus_out = max(i for _, i in SENT)
    os.write(master, b"\x1b[O")          # focus out
    # hidden terminal: do not read the pty at all for 12s
    time.sleep(12)
    sent_while_unfocused = max(i for _, i in SENT) - sent_at_focus_out
    mark = len(buf)
    os.write(master, b"\x1b[I")          # focus in
    drain(2)
    screen = clean(buf[mark:])
    toks = [int(m) for m in re.findall(r'TOK(\d{3})', screen)]
    newest = max(toks) if toks else -1
    expected = max(i for _, i in SENT)
    print(f"sent_at_focus_out={sent_at_focus_out} "
          f"sent_while_unfocused={sent_while_unfocused} "
          f"newest_on_refocus={newest} expected~{expected}")
    # consumed while unfocused: refocus paint already carries a
    # token from deep in the unfocused window (within 4 of latest)
    ok = sent_while_unfocused >= 16 and newest >= expected - 4
    print("PASS" if ok else "FAIL deltas not consumed while unfocused")
    if not ok: print(screen[-2000:])
    os.write(master, b"\x03"); drain(1)
    try: proc.terminate()
    except Exception: pass
    os.close(master)
    if do_assert and not ok: sys.exit(1)

if __name__ == '__main__':
    main()
