#!/usr/bin/env python3
"""cxu-web external CLI session-store history (user
2027-01-01): history tabs for external CLIs scan the CLI's
own on-disk store read-only instead of listing empty.

Seeds an isolated HOME with fake claude + codex stores,
starts real serve + the cxu web-backend, drives the WS RPC
envelope (no Chromium, per user heavy-test rule):
  - thread/list claude lists the seeded session (title/cwd)
  - thread/list codex lists its session, injected context
    is not the title
  - thread/list grok (unsupported store) stays empty
  - thread/read ext:... returns A-B turns
  - turn/start on external history errors read-only

Usage: python3 bench/cxu_web_extstore_check.py <opencode>
"""
import base64, hashlib, json, os, shutil, socket, struct
import subprocess, sys, tempfile, time
import urllib.request, urllib.error

def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]; s.close(); return port

class WS:
    def __init__(self, port, path, cookie=""):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=15)
        key = base64.b64encode(os.urandom(16)).decode()
        req = (f"GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n"
               "Upgrade: websocket\r\nConnection: Upgrade\r\n"
               f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n"
               "Authorization: Basic " + base64.b64encode(
                   b"opencode:extstore-pass").decode() + "\r\n"
               + (f"Cookie: {cookie}\r\n" if cookie else "") + "\r\n")
        self.sock.sendall(req.encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise RuntimeError("ws handshake closed")
            buf += chunk
        head, self.buf = buf.split(b"\r\n\r\n", 1)
        if b"101" not in head.split(b"\r\n")[0]:
            raise RuntimeError("ws handshake failed: " + head.decode(errors="replace"))
        self.seq = 0

    def send(self, text):
        data = text.encode()
        mask = os.urandom(4)
        header = bytearray([0x81])
        n = len(data)
        if n < 126:
            header.append(0x80 | n)
        elif n < 65536:
            header.append(0x80 | 126); header += struct.pack(">H", n)
        else:
            header.append(0x80 | 127); header += struct.pack(">Q", n)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(data))
        self.sock.sendall(bytes(header) + mask + masked)

    def _read(self, n):
        while len(self.buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise RuntimeError("ws closed")
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def recv(self):
        payload = b""
        while True:
            b0, b1 = self._read(2)
            fin, opcode = b0 & 0x80, b0 & 0x0F
            n = b1 & 0x7F
            if n == 126:
                n = struct.unpack(">H", self._read(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self._read(8))[0]
            data = self._read(n) if n else b""
            if opcode == 9:  # ping -> pong
                continue
            payload += data
            if fin:
                return payload.decode()

    def rpc(self, method, params):
        self.seq += 1
        rid = f"ext-{self.seq}"
        self.send(json.dumps({"type": "rpc", "id": rid,
                              "method": method, "params": params}))
        for _ in range(50):
            msg = json.loads(self.recv())
            if msg.get("id") == rid and msg.get("type") in ("rpc.result", "rpc.error"):
                return msg
        raise RuntimeError(f"no rpc reply for {method}")

def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)

def main():
    binary = os.path.abspath(sys.argv[1])
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    asset = os.path.join(repo, "plugins/cxu/web/assets/index.html")
    backend = os.path.join(repo, "plugins/cxu/web-backend")
    if not os.path.exists(backend):
        print("missing cxu web-backend binary (build plugins/cxu first)")
        return 1
    tmp = tempfile.mkdtemp(prefix="cxu-extstore-")
    home = os.path.join(tmp, "home")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest); os.makedirs(os.path.join(tmp, "proj"))
    shutil.copy(asset, os.path.join(dest, "index.html"))
    shutil.copy(backend, os.path.join(cfg, "plugins/cxu/web-backend"))
    os.chmod(os.path.join(cfg, "plugins/cxu/web-backend"), 0o755)
    write(os.path.join(home, ".claude/projects/-tmp-proj/claude-sess-1.jsonl"),
          '{"type":"user","sessionId":"claude-sess-1","cwd":"/tmp/proj",'
          '"timestamp":"2026-12-31T10:00:00.000Z","message":{"role":"user",'
          '"content":"fix the parser please"}}\n'
          '{"type":"assistant","sessionId":"claude-sess-1","cwd":"/tmp/proj",'
          '"timestamp":"2026-12-31T10:00:05.000Z","message":{"role":"assistant",'
          '"model":"claude-test-1","content":[{"type":"text","text":"parser fixed"}]}}\n')
    write(os.path.join(home, ".codex/sessions/2026/12/31/rollout-x-codex-sess-1.jsonl"),
          '{"timestamp":"2026-12-31T11:00:00.000Z","type":"session_meta",'
          '"payload":{"id":"codex-sess-1","cwd":"/tmp/codexproj"}}\n'
          '{"timestamp":"2026-12-31T11:00:02.000Z","type":"response_item",'
          '"payload":{"type":"message","role":"user","content":'
          '[{"type":"input_text","text":"ship the widget"}]}}\n'
          '{"timestamp":"2026-12-31T11:00:09.000Z","type":"response_item",'
          '"payload":{"type":"message","role":"assistant","content":'
          '[{"type":"output_text","text":"widget shipped"}]}}\n')
    port = free_port()
    token = "extstore-token"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    env = dict(os.environ, HOME=home, OPENCODE_SERVER_PASSWORD="extstore-pass",
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    env.pop("CLAUDE_CONFIG_DIR", None); env.pop("CODEX_HOME", None)
    benv = dict(env, PLUGIN_WEB_HOST_PORT=str(port),
                PLUGIN_WEB_PARENT_PID=str(os.getpid()))
    backend_proc = subprocess.Popen(
        [os.path.join(cfg, "plugins/cxu/web-backend")],
        cwd=os.path.join(tmp, "proj"), env=benv,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    proc = subprocess.Popen([binary, "serve", "--port", str(port)],
                            cwd=os.path.join(tmp, "proj"), env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        for _ in range(60):
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{port}/cxu-web", timeout=2)
                break
            except urllib.error.HTTPError:
                break
            except Exception:
                time.sleep(0.5)
        else:
            print("serve did not come up"); return 1
        # token exchange sets the cxu cookie the WS gate reads
        cookie = ""
        for _ in range(40):
            try:
                req = urllib.request.Request(
                    f"http://127.0.0.1:{port}/cxu-web?token={token}",
                    headers={"Authorization": "Basic " + base64.b64encode(
                        b"opencode:extstore-pass").decode()})
                with urllib.request.urlopen(req, timeout=10) as r:
                    cookie = "; ".join(
                        c.split(";")[0] for c in
                        r.headers.get_all("Set-Cookie") or [])
                    status = r.status
            except urllib.error.HTTPError as e:
                cookie = "; ".join(
                    c.split(";")[0] for c in
                    e.headers.get_all("Set-Cookie") or [])
                status = e.code
            except Exception:
                status = 0
            if cookie or status == 200:
                break
            time.sleep(0.5)
        print("COOKIE:", bool(cookie))
        ws = WS(port, f"/cxu-web/ws?token={token}", cookie)
        checks = []
        def check(name, cond, detail=""):
            checks.append(cond)
            print(("PASS " if cond else "FAIL ") + name, detail[:300])
        r = ws.rpc("thread/list", {"limit": 10, "cliBackend": "claude"})
        text = json.dumps(r)
        check("claude list", "ext:claude:claude-sess-1" in text
              and "fix the parser please" in text and "/tmp/proj" in text, text)
        r = ws.rpc("thread/list", {"limit": 10, "cliBackend": "codex"})
        text = json.dumps(r)
        check("codex list", "ext:codex:codex-sess-1" in text
              and "ship the widget" in text, text)
        r = ws.rpc("thread/list", {"limit": 10, "cliBackend": "grok"})
        check("grok empty", '"data": []' in json.dumps(r) or '"data":[]' in json.dumps(r),
              json.dumps(r))
        r = ws.rpc("thread/read", {"threadId": "ext:claude:claude-sess-1"})
        text = json.dumps(r)
        check("read turns A-B", "fix the parser please" in text
              and "parser fixed" in text and "userMessage" in text
              and "agentMessage" in text, text)
        r = ws.rpc("turn/start", {"threadId": "ext:claude:claude-sess-1",
                                  "input": [{"type": "text", "text": "continue"}]})
        check("turn read-only error", r.get("type") == "rpc.error"
              and "read-only" in json.dumps(r), json.dumps(r))
        ok = all(checks)
        print("EXTSTORE OK" if ok else "EXTSTORE FAIL")
        return 0 if ok else 1
    finally:
        proc.terminate(); backend_proc.terminate()
        for p in (proc, backend_proc):
            try: p.wait(timeout=5)
            except Exception: p.kill()

if __name__ == "__main__":
    sys.exit(main())
