#!/usr/bin/env python3
"""Manual /compact must not freeze the TUI (user 2026-12-30).

Long-ish session (several large turns), then /compact against a
mock summary call that streams slowly for ~8s. While it runs:
- pty frame writes must keep arriving (max gap bounded),
- typing in the composer must echo promptly,
- the compaction divider/spinner must be visible.

Usage: compact_frame_check.py <occ-binary> [--assert]
"""
import json, os, pty, re, select, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

COMPACT_SECONDS = 8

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
        is_compact = ('summar' in text.lower() and 'compact' in text.lower()) \
            or 'summary' in text.lower()
        def chunk(delta, finish=None):
            return ('data: ' + json.dumps({
                "id": "c1", "object": "chat.completion.chunk", "created": 1,
                "model": "mock-1", "choices": [{"index": 0, "delta": delta,
                "finish_reason": finish}]}) + '\n\n').encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
        try:
            if is_compact:
                self.wfile.write(chunk({"role": "assistant",
                                        "content": "SUMMARY-START "}))
                self.wfile.flush()
                end = time.time() + COMPACT_SECONDS
                i = 0
                while time.time() < end:
                    time.sleep(0.5)
                    i += 1
                    self.wfile.write(chunk({"content": f"part{i} "}))
                    self.wfile.flush()
                self.wfile.write(chunk({"content": "SUMMARY-DONE"}))
            else:
                self.wfile.write(chunk({"role": "assistant",
                                        "content": "ANSWER " + "x" * 8000}))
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
    server = HTTPServer(('127.0.0.1', 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix='compactframe-')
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
    stamps = []
    def drain(seconds, record=False):
        nonlocal buf
        end = time.time() + seconds
        while time.time() < end:
            r, _, _ = select.select([master], [], [], 0.02)
            if r:
                try: data = os.read(master, 65536)
                except OSError: break
                if not data: break
                buf += data
                if record: stamps.append(time.time())
    def wait_for(marker, seconds=15):
        end = time.time() + seconds
        while time.time() < end:
            if marker in clean(buf): return True
            drain(0.2)
        return marker in clean(buf)

    drain(4)
    # Build a long-ish history: 6 large turns.
    for i in range(6):
        os.write(master, (f"turn{i} hello").encode())
        drain(0.5)
        os.write(master, b"\r")
        if not wait_for("ANSWER", 20):
            print("FAIL: turn did not answer"); print(clean(buf)[-1500:])
            proc.kill(); return 1
        drain(1.0)
        buf = b""
    # /compact
    os.write(master, b"/compact")
    drain(0.6)
    t0 = time.time()
    os.write(master, b"\r")
    drain(1.5, record=True)
    divider = ("Compaction" in clean(buf))
    # Typing echo during compaction.
    mark = len(buf)
    echo_t0 = time.time()
    os.write(master, b"ECHOCHECK")
    echo_latency = None
    end = time.time() + 4
    while time.time() < end:
        drain(0.05, record=True)
        if "ECHOCHECK" in clean(buf[mark:]):
            echo_latency = time.time() - echo_t0
            break
    # Keep recording frames until summary lands.
    while time.time() - t0 < COMPACT_SECONDS + 10:
        drain(0.2, record=True)
        if "SUMMARY-DONE" in clean(buf) or "Compaction" in clean(buf) \
                and time.time() - t0 > COMPACT_SECONDS + 3:
            break
    drain(2)
    gaps = [b - a for a, b in zip(stamps, stamps[1:])]
    max_gap = max(gaps) if gaps else 999
    print(f"divider visible: {divider}")
    print(f"frame writes during compact: {len(stamps)}")
    print(f"max frame gap: {max_gap:.2f}s")
    print(f"typing echo latency: {echo_latency}")
    ok = divider and max_gap < 1.0 and echo_latency is not None \
        and echo_latency < 1.0 and len(stamps) >= 20
    print("PASS" if ok else "FAIL")
    if not ok:
        print(clean(buf)[-2000:])
    proc.kill()
    return 0 if (ok or not do_assert) else 1

if __name__ == "__main__":
    sys.exit(main())
