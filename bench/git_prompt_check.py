#!/usr/bin/env python3
"""Git credential prompt must never reach the TUI tty.

Reproduces the 2026-12-30 screenshot: a tool subprocess running
git against a 401 endpoint prompts "Username for ..." on
/dev/tty directly (bypassing a devnull stdin), writing over the
composer while TUI raw-mode input eats the answer.

Control (no GIT_TERMINAL_PROMPT): prompt appears on the pty and
git blocks.  Fixed shape (stdin=/dev/null +
GIT_TERMINAL_PROMPT=0 + GCM_INTERACTIVE=never, as forced by
Platform.Process.noninteractive_env / savm / swarm): git exits
promptly with an explicit error and nothing reaches the pty.
Local 127.0.0.1 only.
"""
import http.server
import os
import pty
import select
import subprocess
import sys
import tempfile
import threading
import time


class Unauthorized(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(401)
        self.send_header("WWW-Authenticate", 'Basic realm="git"')
        self.end_headers()

    def log_message(self, *args):
        pass


def run_in_pty(argv, env, timeout=10):
    """Spawn argv with the pty slave as controlling tty, stdin
    /dev/null (the captured-subprocess shape).  Return
    (exit_code_or_None, pty_output, captured_output)."""
    master, slave = pty.openpty()
    proc = subprocess.Popen(
        argv,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        env=env,
        preexec_fn=lambda: (os.setsid(), __import__("fcntl").ioctl(slave, 0x540E, 0)),
        close_fds=True,
    )
    os.close(slave)
    pty_out = b""
    deadline = time.time() + timeout
    os.set_blocking(master, False)
    while time.time() < deadline:
        ready, _, _ = select.select([master], [], [], 0.2)
        if ready:
            try:
                chunk = os.read(master, 4096)
            except OSError:
                chunk = b""
            pty_out += chunk
        if proc.poll() is not None:
            break
    code = proc.poll()
    if code is None:
        proc.kill()
    captured = proc.communicate(timeout=5)[0] or b""
    try:
        while True:
            chunk = os.read(master, 4096)
            if not chunk:
                break
            pty_out += chunk
    except OSError:
        pass
    os.close(master)
    return code, pty_out, captured


def main():
    server = http.server.HTTPServer(("127.0.0.1", 0), Unauthorized)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{port}/repo.git"
    failures = []
    with tempfile.TemporaryDirectory() as home:
        base_env = dict(os.environ)
        base_env.update(
            HOME=home,
            GIT_CONFIG_NOSYSTEM="1",
            GIT_CONFIG_GLOBAL=os.path.join(home, ".gitconfig"),
        )
        base_env.pop("GIT_TERMINAL_PROMPT", None)
        base_env.pop("GCM_INTERACTIVE", None)
        argv = ["git", "ls-remote", url]

        # Control: prompt leaks to the tty and git blocks.
        code, pty_out, _ = run_in_pty(argv, base_env, timeout=6)
        if b"Username" in pty_out and code is None:
            print("control: prompt leaked to tty and blocked (bug reproduced)")
        else:
            print(f"control: code={code} pty={pty_out!r} (leak not reproduced)")

        # Fixed shape.
        fixed_env = dict(base_env, GIT_TERMINAL_PROMPT="0", GCM_INTERACTIVE="never")
        start = time.time()
        code, pty_out, captured = run_in_pty(argv, fixed_env, timeout=10)
        elapsed = time.time() - start
        if code is None:
            failures.append("fixed shape still blocks")
        if b"Username" in pty_out:
            failures.append(f"prompt reached tty: {pty_out!r}")
        if b"terminal prompts disabled" not in captured:
            failures.append(f"no explicit error in output: {captured!r}")
        print(
            f"fixed: code={code} elapsed={elapsed:.1f}s "
            f"pty={pty_out!r} captured={captured.decode(errors='replace').strip()!r}"
        )
    server.shutdown()
    if failures:
        print("FAIL:", "; ".join(failures))
        return 1
    print("PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
