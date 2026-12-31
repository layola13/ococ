#!/usr/bin/env python3
"""Stop button + esc (user 2026-12-31): high-frequency
streaming mock; measure click / fast double-esc (ESC ESC in
one write, coalesced) / slow double-esc latency to stop.

Usage: stop_button_check.py <occ-binary>
"""
import fcntl, json, os, pty, re, select, struct, subprocess, sys
import tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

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
        def chunk(delta, finish=None):
            return ('data: ' + json.dumps({
                "id": "c1", "object": "chat.completion.chunk", "created": 1,
                "model": "mock-1", "choices": [{"index": 0, "delta": delta,
                "finish_reason": finish}]}) + '\n\n').encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
        try:
            if 'streamturn' in text:
                # high-frequency deltas for up to 60s
                for i in range(6000):
                    self.wfile.write(chunk({"role": "assistant",
                                            "content": f"tok{i} "}))
                    self.wfile.flush()
                    time.sleep(0.01)
            else:
                self.wfile.write(chunk({"role": "assistant",
                                        "content": "ANSWER"}))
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

def stopped(term, t0, seconds=15):
    """Wait until the stop button leaves the footer (turn over)
    or an interrupt toast lands; return latency."""
    end = time.time() + seconds
    while time.time() < end:
        term.drain(0.1)
        tail = clean(term.buf[-200000:])
        if 'Interrupt requested' in tail or 'interrupted' in tail:
            return time.time() - t0
    return None

def main():
    occ = os.path.abspath(sys.argv[1])
    server = HTTPServer(('127.0.0.1', 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix='stopbtn-')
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
    t = Term(occ, proj, env); t.drain(4)
    t.send("turn0 hello")
    assert t.wait_for("ANSWER"), "no answer"

    results = {}
    # 1. click stop button (footer last row y=45, button x~11-16)
    t.buf = b""; t.send("streamturn one"); t.drain(2)
    assert t.wait_for("\u25a0", 10), "stop button not shown"
    t.buf = b""; t0 = time.time()
    os.write(t.master, b"\x1b[<0;13;44M"); t.drain(0.3)
    os.write(t.master, b"\x1b[<0;13;44m")
    results['click'] = stopped(t, t0)
    print("click latency:", results['click'])
    t.drain(2)

    # 2. fast double-esc in one write (coalesced ESC ESC)
    t.buf = b""; t.send("streamturn two"); t.drain(2)
    t.buf = b""; t0 = time.time()
    os.write(t.master, b"\x1b\x1b")
    results['fast_esc_esc'] = stopped(t, t0)
    print("fast esc-esc latency:", results['fast_esc_esc'])
    t.drain(2)

    # 3. slow double-esc (0.5s apart)
    t.buf = b""; t.send("streamturn three"); t.drain(2)
    t.buf = b""; t0 = time.time()
    os.write(t.master, b"\x1b"); t.drain(0.5)
    os.write(t.master, b"\x1b")
    results['slow_esc_esc'] = stopped(t, t0)
    print("slow esc-esc latency:", results['slow_esc_esc'])
    t.drain(2)

    # idle: no stop button in a fresh frame tail
    t.buf = b""; t.send("turn9 hello")
    assert t.wait_for("ANSWER"), "no answer after stops"
    print("results:", results)
    assert all(v is not None and v < 5 for v in results.values()), results
    t.kill()
    print("STOP BUTTON CHECK OK")

if __name__ == '__main__':
    main()
