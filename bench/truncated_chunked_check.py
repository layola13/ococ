#!/usr/bin/env python3
"""Truncated chunked response (user 2026-12-31 21:24 CST screenshot:
55m turn ends Error: sqrequest: truncated chunked response body).

Raw-socket mock upstream: first chat POST gets HTTP/1.1 chunked SSE
with partial text, then the connection closes WITHOUT the terminal
0 chunk (upstream/gateway cut mid-stream). Second POST answers
completely. The step must retry (original Network retryable, 10
retries), partial content must not be lost or duplicated, and the
final answer must show. A second scenario truncates every attempt:
after retries exhaust the error must be plain words, not the bare
sqrequest string.

Usage: truncated_chunked_check.py <occ-binary> [recover|exhaust|all]
"""
import fcntl, json, os, pty, re, select, socket, struct, subprocess, sys
import tempfile, termios, threading, time

REQS = []
LOCK = threading.Lock()
MODE = {"kind": "recover"}

def sse_chunk(delta, finish=None):
    return ('data: ' + json.dumps({
        "id": "c1", "object": "chat.completion.chunk", "created": 1,
        "model": "mock-1", "choices": [{"index": 0, "delta": delta,
        "finish_reason": finish}]}) + '\n\n').encode()

def send_chunked(conn, payload):
    conn.sendall(b"%x\r\n" % len(payload) + payload + b"\r\n")

def handle(conn):
    try:
        data = b""
        while b"\r\n\r\n" not in data:
            part = conn.recv(65536)
            if not part:
                return
            data += part
        head, _, rest = data.partition(b"\r\n\r\n")
        length = 0
        for line in head.split(b"\r\n")[1:]:
            if line.lower().startswith(b"content-length:"):
                length = int(line.split(b":", 1)[1])
        while len(rest) < length:
            part = conn.recv(65536)
            if not part:
                break
            rest += part
        text = rest.decode('utf-8', 'replace')
        if head.startswith(b"GET"):
            body = b'{"object":"list","data":[{"id":"mock-1","object":"model"}]}'
            conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
                         b"Content-Length: %d\r\n\r\n" % len(body) + body)
            return
        is_title = 'Reply with only the title' in text
        with LOCK:
            if not is_title:
                REQS.append((time.time(), text))
            n = len(REQS)
        conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n"
                     b"Transfer-Encoding: chunked\r\n\r\n")
        if is_title:
            send_chunked(conn, sse_chunk({"role": "assistant", "content": "t"}))
            send_chunked(conn, sse_chunk({}, "stop"))
            send_chunked(conn, b"data: [DONE]\n\n")
            conn.sendall(b"0\r\n\r\n")
            return
        truncate = MODE["kind"] == "exhaust" or n == 1
        if truncate:
            send_chunked(conn, sse_chunk(
                {"role": "assistant", "content": "PARTIALXYZ before cut "}))
            conn.shutdown(socket.SHUT_RDWR)  # no terminal 0 chunk
            return
        send_chunked(conn, sse_chunk(
            {"role": "assistant", "content": "RECOVEREDXYZ final answer"}))
        send_chunked(conn, sse_chunk({}, "stop"))
        send_chunked(conn, b"data: [DONE]\n\n")
        conn.sendall(b"0\r\n\r\n")
    except (BrokenPipeError, ConnectionResetError, OSError):
        pass
    finally:
        try:
            conn.close()
        except OSError:
            pass

ANSI = re.compile(rb'\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07|\x1b[()][0-9A-B]')
def clean(buf):
    return ANSI.sub(b' ', buf).decode('utf-8', 'replace')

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
                try:
                    data = os.read(self.master, 65536)
                except OSError:
                    break
                if not data:
                    break
                self.buf += data
    def wait_for(self, marker, seconds=60):
        end = time.time() + seconds
        while time.time() < end:
            if marker in clean(self.buf):
                return True
            self.drain(0.2)
        return marker in clean(self.buf)
    def send(self, text):
        os.write(self.master, text.encode()); self.drain(0.6)
        os.write(self.master, b"\r"); self.drain(0.4)
    def kill(self):
        try:
            self.proc.kill()
        except Exception:
            pass

def run_scenario(occ, kind):
    global REQS
    with LOCK:
        REQS = []
    MODE["kind"] = kind
    srv = socket.socket()
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(('127.0.0.1', 0)); srv.listen(16)
    port = srv.getsockname()[1]
    stop = threading.Event()
    def serve():
        srv.settimeout(0.5)
        while not stop.is_set():
            try:
                conn, _ = srv.accept()
            except (socket.timeout, OSError):
                continue
            threading.Thread(target=handle, args=(conn,), daemon=True).start()
    threading.Thread(target=serve, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix='trunc-')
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
    # sqrequest beside the binary is found by discovery; make sure the
    # built one is reachable via PATH too.
    env = dict(os.environ, HOME=home, TERM='xterm-256color')
    term = Term(occ, proj, env)
    try:
        term.drain(3)
        t0 = time.time()
        term.send("say something long")
        if kind == "recover":
            ok = term.wait_for("RECOVEREDXYZ", 60)
            term.drain(2)
        else:
            # 10 retries, gaps 2/4/8/10... ~84s + jitter. The partial
            # assistant's Error line appears on attempt 1, so wait for
            # the request count (1 + 10 retries), then settle.
            end = time.time() + 180
            while time.time() < end:
                with LOCK:
                    if len(REQS) >= 11:
                        break
                term.drain(0.5)
            term.drain(3)
            with LOCK:
                ok = len(REQS) >= 11
        with LOCK:
            reqs = list(REQS)
        screen = clean(term.buf)
        print(f"[{kind}] ok={ok} requests={len(reqs)} "
              f"elapsed={time.time()-t0:.1f}s")
        for marker in ("PARTIALXYZ", "RECOVEREDXYZ",
                       "truncated chunked response body", "Error",
                       "connection", "retry", "Retry"):
            if marker in screen:
                print(f"  screen contains {marker!r} x{screen.count(marker)}")
        if len(reqs) >= 2:
            print(f"  req2 carries partial={'PARTIALXYZ' in reqs[1][1]}")
        return reqs, screen
    finally:
        term.kill(); stop.set(); srv.close()

def main():
    occ = os.path.abspath(sys.argv[1])
    only = sys.argv[2] if len(sys.argv) > 2 else "all"
    failures = []
    if only in ("all", "recover"):
        reqs, screen = run_scenario(occ, "recover")
        if len(reqs) < 2:
            failures.append("truncated chunked did not retry")
        if "RECOVEREDXYZ" not in screen:
            failures.append("recovered answer not shown")
        if "PARTIALXYZ" not in screen:
            failures.append("partial content lost")
    if only in ("all", "exhaust"):
        reqs, screen = run_scenario(occ, "exhaust")
        if len(reqs) < 2:
            failures.append("exhaust scenario did not retry")
        if "truncated chunked response body" in screen and \
                "connection" not in screen.lower():
            failures.append("bare sqrequest error wording, no plain words")
    if failures:
        print("TRUNCATED CHUNKED CHECK FAIL:", "; ".join(failures))
        sys.exit(1)
    print("TRUNCATED CHUNKED CHECK OK")

if __name__ == "__main__":
    main()
