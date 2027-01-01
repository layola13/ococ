#!/usr/bin/env python3
"""2.7 cherry-pick #6 TUI small items, pty true-flow check.

Against a local mock provider in the real TUI:
  1. send a prompt, get a reply (session exists);
  2. /side <question> runs the /btw flow and opens the answer
     dialog (alias, #76909);
  3. /usage opens the usage view (ctrl+u no longer bound,
     #69819; keybind default is unit-tested);
  4. /connect -> Anthropic -> Claude Agent method opens the
     setup step showing `claude auth login` guidance without
     connecting (#76361); esc leaves it.

Usage: cherry27_tui6_check.py <occ-binary>
"""
import fcntl, json, os, pty, re, select, struct, subprocess, sys
import tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer


class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        body = b'{"object":"list","data":[{"id":"mock-1","object":"model"}]}'
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        try:
            req = json.loads(raw)
        except Exception:
            req = {}
        title = "Reply with only the title" in json.dumps(req)

        def chunk(delta, finish=None):
            return ("data: " + json.dumps({
                "id": "c1", "object": "chat.completion.chunk", "created": 1,
                "model": "mock-1",
                "choices": [{"index": 0, "delta": delta,
                             "finish_reason": finish}]}) + "\n\n").encode()

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        try:
            text = "Mock Title" if title else "MOCK-OK answer"
            self.wfile.write(chunk({"role": "assistant", "content": text}))
            self.wfile.write(chunk({}, "stop"))
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass


ANSI = re.compile(rb"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07|\x1b[()][0-9A-B]")


def clean(buf):
    return ANSI.sub(b" ", buf).decode("utf-8", "replace")


def main():
    occ = os.path.abspath(sys.argv[1])
    server = HTTPServer(("127.0.0.1", 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix="cherry27tui6-")
    home = os.path.join(scratch, "home")
    proj = os.path.join(scratch, "proj")
    cfgdir = os.path.join(home, ".config", "opencode")
    os.makedirs(cfgdir)
    os.makedirs(proj)
    with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
        json.dump({
            "model": "mock/mock-1",
            "provider": {"mock": {
                "npm": "@ai-sdk/openai-compatible", "name": "Mock",
                "options": {"baseURL": f"http://127.0.0.1:{port}/v1",
                            "apiKey": "test"},
                "models": {"mock-1": {"name": "Mock 1", "limit": {
                    "context": 200000, "output": 32000}}}}},
        }, f)
    subprocess.run(["git", "init", "-q", proj], check=False)
    env = dict(os.environ, HOME=home, TERM="xterm-256color",
               OPENCODE_CONFIG_DIR=cfgdir,
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    master, slave = pty.openpty()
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
                try:
                    data = os.read(master, 65536)
                except OSError:
                    break
                if not data:
                    break
                buf += data

    def wait_for(marker, seconds=20, since=0):
        end = time.time() + seconds
        while time.time() < end:
            if marker in clean(buf[since:]):
                return True
            drain(0.2)
        return marker in clean(buf[since:])

    results = []

    def check(name, ok):
        results.append((name, ok))
        print(f"{name}: {'OK' if ok else 'FAIL'}")
        if not ok:
            print(clean(buf)[-1500:])

    def submit_slash(cmd, marker):
        """Type a slash command and submit; autocomplete timing can
        eat the first enter (completion instead of submit), so
        clear and retry until the marker lands."""
        for _ in range(4):
            mark = len(buf)
            os.write(master, cmd.encode())
            drain(0.6)
            os.write(master, b"\r")
            if wait_for(marker, seconds=5, since=mark):
                return True
            os.write(master, b"\x15")  # ctrl+u clear line
            drain(0.5)
        return False

    wait_for("Mock 1", seconds=20)
    drain(1)
    # 1. a real turn so /side has a session
    mark = len(buf)
    os.write(master, b"hello there")
    drain(0.4)
    os.write(master, b"\r")
    check("turn reply", wait_for("MOCK-OK", since=mark))
    drain(1)

    # 3. /usage opens (usage view / limits)
    check("/usage opens", submit_slash("/usage", "Usage"))
    os.write(master, b"\x1b")
    drain(1.5)

    # 2. /side alias runs btw and opens the answer dialog
    mark = len(buf)
    os.write(master, b"/side why mock")
    drain(0.4)
    os.write(master, b"\r")
    check("/side answer dialog",
          wait_for("/btw", since=mark) and wait_for("MOCK-OK", since=mark))
    os.write(master, b"\x1b")
    drain(1.5)

    # 4. /connect -> anthropic -> claude setup guidance
    check("/connect list", submit_slash("/connect", "Anthropic"))
    os.write(master, b"anthropic")
    drain(0.8)
    os.write(master, b"\r")
    drain(1.2)
    # method list: Claude Agent external leads; enter picks it
    mark = len(buf)
    os.write(master, b"\r")
    check("claude setup guidance",
          wait_for("claude auth login", since=mark)
          and wait_for("Connect Claude Agent", since=mark))
    check("claude setup copy/connect actions",
          wait_for("copy command", since=mark))
    os.write(master, b"\x1b")
    drain(1.5)

    try:
        os.write(master, b"\x03\x03")
        drain(1)
    except OSError:
        pass
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except Exception:
        proc.kill()
    failed = [name for name, ok in results if not ok]
    print("cherry27_tui6_check:", "FAIL " + ", ".join(failed) if failed else "all OK")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
