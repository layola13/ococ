#!/usr/bin/env python3
"""Slash commands during streaming: pty drive of the real TUI against
a local mock provider that thinks silently for a long turn. While the
turn runs, each slash command is typed and its visible effect must
land BEFORE the turn settles (user rule 2026-12-29: commands that do
not affect the conversation take effect immediately; turn-dependent
ones queue with an explicit notice).

Usage: slash_stream_check.py <occ-binary> [--assert]
"""
import json, os, pty, re, select, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

TURN_SECONDS = 40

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
        def chunk(delta, finish=None):
            return ('data: ' + json.dumps({
                "id": "c1", "object": "chat.completion.chunk", "created": 1,
                "model": "mock-1", "choices": [{"index": 0, "delta": delta,
                "finish_reason": finish}]}) + '\n\n').encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
        try:
            # first token so the turn is visibly streaming, then think
            self.wfile.write(chunk({"role": "assistant", "content": "THINKING-START "}))
            self.wfile.flush()
            time.sleep(TURN_SECONDS)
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
    server = HTTPServer(('127.0.0.1', 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix='slashstream-')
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
    def wait_for(marker, seconds=6):
        end = time.time() + seconds
        while time.time() < end:
            if marker in clean(buf):
                return True
            drain(0.2)
        return marker in clean(buf)
    results = []
    def check(name, typed, marker, close=b"\x1b"):
        """Type a slash command mid-turn; marker must appear while the
        turn is still running (DONE-OK not yet seen)."""
        start = len(buf)
        os.write(master, typed.encode())
        drain(0.4)
        os.write(master, b"\r")
        ok = False
        end = time.time() + 4
        while time.time() < end:
            drain(0.2)
            if marker in clean(buf[start:]):
                ok = True; break
        still_running = "DONE-OK" not in clean(buf)
        results.append((name, ok and still_running))
        print(f"{name}: {'IMMEDIATE' if ok and still_running else 'DEAD/DEFERRED'}")
        if not ok: print(clean(buf[start:])[-1200:])
        if close:
            os.write(master, close); drain(0.6)
    drain(4)
    os.write(master, b"go wait\r")
    if not wait_for("interrupt", 10):
        print("FAIL turn never started"); print(clean(buf)[-3000:]); sys.exit(2)
    drain(1)
    # state toggles (the reported /memory case)
    check("/memory status", "/memory status", "home-memory) is", close=None)
    check("/memory on", "/memory on", "Saved to global config", close=None)
    check("/memory off", "/memory off", "Saved to global config", close=None)
    check("/fps status", "/fps status", "Show FPS is", close=None)
    check("/fps on", "/fps on", "Show FPS is on", close=None)
    check("/fps off", "/fps off", "Show FPS is off", close=None)
    # dialogs / panels
    check("/help", "/help", "all available actions")
    check("/models", "/models", "Switch model")
    check("/themes", "/themes", "Switch theme")
    check("/sessions", "/sessions", "Switch session")
    check("/icon-mean", "/icon-mean", "Icon meanings")
    check("/agents", "/agents", "Switch agent")
    check("/settings", "/settings", "Appearance")
    check("/status", "/status", "MCP")
    check("/usage", "/usage", "Usage")
    # turn-dependent: explicit queued notice, not silent
    check("/compact queued-notice", "/compact", "queued", close=None)
    os.write(master, b"\x03"); drain(1)
    try: proc.terminate()
    except Exception: pass
    os.close(master)
    bad = [n for n, ok in results if not ok]
    print(f"{len(results)-len(bad)}/{len(results)} immediate")
    if do_assert and bad:
        print("FAIL slash during streaming:", bad); sys.exit(1)
    print("PASS" if not bad else "FAIL")

if __name__ == '__main__':
    main()
