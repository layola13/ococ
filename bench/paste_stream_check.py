#!/usr/bin/env python3
"""Paste while a turn streams (user 2026-12-30: idle paste fast,
paste during model running froze minutes). Mock streams a token
every 0.2s; mid-stream we bracketed-paste 40 lines, then ~80KB,
and time until each folded [Pasted ~N lines] chip paints. Also
checks the stream kept advancing after the paste (the batch must
not wedge the turn) and a probe key echoes.

Usage: paste_stream_check.py <occ-binary> [--budget SECONDS]
Exit 1 if either chip takes >= 5s (or misses the budget)."""
import fcntl, json, os, pty, re, select, struct, subprocess, sys
import tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SENT = [0]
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
        try:
            for i in range(3000):
                SENT[0] = i
                self.wfile.write(chunk({"role": "assistant",
                                        "content": f"TOK{i:04d} "}))
                self.wfile.flush()
                time.sleep(0.2)
            self.wfile.write(chunk({}, "stop"))
            self.wfile.write(b'data: [DONE]\n\n'); self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

ANSI = re.compile(rb'\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07|\x1b[()][0-9A-B]')
def clean(buf):
    return ANSI.sub(b' ', buf).decode('utf-8', 'replace')

def main():
    occ = os.path.abspath(sys.argv[1])
    budget = 20.0
    if "--budget" in sys.argv:
        budget = float(sys.argv[sys.argv.index("--budget") + 1])
    server = ThreadingHTTPServer(('127.0.0.1', 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix='pastestream-')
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
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
    proc = subprocess.Popen([occ], cwd=proj, env=env, stdin=slave,
                            stdout=slave, stderr=slave, close_fds=True)
    os.close(slave)
    buf = b""
    def drain_until(pred, timeout):
        nonlocal buf
        end = time.time() + timeout
        while time.time() < end:
            if pred(clean(buf)):
                return True
            r, _, _ = select.select([master], [], [], 0.05)
            if r:
                try: data = os.read(master, 65536)
                except OSError: break
                if not data: break
                buf += data
        return pred(clean(buf))
    failures = []
    try:
        drain_until(lambda s: len(s) > 200, 15)
        time.sleep(1.0)
        os.write(master, b"go\r")
        if not drain_until(lambda s: "TOK0002" in s, 20):
            print("FAIL turn never streamed"); print(clean(buf)[-2000:])
            return 2
        for lines in (40, 1000):  # 40 lines, then ~80KB
            body = "\n".join(("line %04d " % i) + "x" * 70
                             for i in range(lines))
            chip = "[Pasted ~%d lines]" % lines
            mark = len(buf)
            sent_before = SENT[0]
            t0 = time.time()
            os.write(master, b"\x1b[200~" + body.encode() + b"\x1b[201~")
            ok = drain_until(lambda s: chip in clean(buf[mark:]), budget)
            dt = time.time() - t0
            print("streaming paste lines=%d bytes=%d chip=%s %.2fs "
                  "tokens_sent_during=%d"
                  % (lines, len(body), ok, dt, SENT[0] - sent_before))
            if not (ok and dt < 5):
                failures.append("paste %d lines %.2fs" % (lines, dt))
                break
            # stream must still advance after the paste batch
            tok = SENT[0]
            ok2 = drain_until(
                lambda s: ("TOK%04d" % (tok + 3)) in clean(buf[mark:]), 5)
            print("stream advanced after paste: %s" % ok2)
            if not ok2:
                failures.append("stream wedged after %d-line paste" % lines)
                break
        if not failures:
            # CRLF paste mid-stream: line count must not double
            crlf = "\r\n".join("crlf line %d abcdefghij" % i
                                for i in range(30))
            mark = len(buf)
            t0 = time.time()
            os.write(master, b"\x1b[200~" + crlf.encode() + b"\x1b[201~")
            ok = drain_until(
                lambda s: "[Pasted ~30 lines]" in clean(buf[mark:]), 5)
            print("streaming CRLF paste chip=%s %.2fs"
                  % (ok, time.time() - t0))
            if not ok:
                failures.append("CRLF paste mid-stream")
            # plain typing mid-stream still echoes (batch path)
            mark = len(buf)
            os.write(master, b"hello-stream")
            ok = drain_until(
                lambda s: "hello-stream" in clean(buf[mark:]), 5)
            print("streaming plain typing echo=%s" % ok)
            if not ok:
                failures.append("plain typing mid-stream")
        print("FAILURES", failures)
        return 1 if failures else 0
    finally:
        try: proc.kill()
        except Exception: pass
        os.close(master)

if __name__ == '__main__':
    sys.exit(main())
