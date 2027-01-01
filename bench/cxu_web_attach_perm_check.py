#!/usr/bin/env python3
"""cxu-web 节4 live check: attachment upload + permission
approval card + terminal image paste upload route.

Real serve + real cxu web-backend process, mock OpenAI
upstream on 127.0.0.1 only, no Chromium (parent runs the
browser gate separately):

1. POST /api/attachments/upload (multipart, the exact
   Composer/terminalImagePaste shape) -> {path, mediaType,
   size}, bytes on disk under cxu-web-uploads.
2. WS thread/start (workspaceAsk preset) + turn/start with
   a localImage input referencing the uploaded path -> the
   mock upstream receives the image and the turn completes.
3. turn/start asking the mock for a bash tool call under
   workspaceAsk -> codex.serverRequest approval card;
   serverResponse decline -> command never runs, turn
   settles; second turn, accept -> command runs (file
   appears), serverRequest/resolved observed.

Usage: python3 bench/cxu_web_attach_perm_check.py <opencode>
"""
import base64, hashlib, json, os, shutil, socket, struct
import subprocess, sys, tempfile, threading, time
import urllib.request, urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MOCK_LOG = []
PROJ = ""

class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        try:
            payload = json.loads(body)
        except Exception:
            payload = {}
        model = payload.get("model", "?")
        msgs = payload.get("messages") or []
        def msg_text(m):
            c = m.get("content")
            if isinstance(c, str):
                return c
            if isinstance(c, list):
                return " ".join(str(x.get("text", "")) for x in c
                                if isinstance(x, dict))
            return ""
        def has_image(m):
            c = m.get("content")
            if isinstance(c, list):
                return any(isinstance(x, dict) and
                           (x.get("type") in ("image_url", "image", "input_image")
                            or "image_url" in x)
                           for x in c)
            return False
        users = [m for m in msgs if m.get("role") == "user"]
        last_user = msg_text(users[-1]) if users else ""
        last_user_idx = max((i for i, m in enumerate(msgs)
                             if m.get("role") == "user"), default=-1)
        has_tool_result = any(m.get("role") == "tool"
                              for m in msgs[last_user_idx + 1:])
        MOCK_LOG.append({"path": self.path, "model": model,
                         "last_user": last_user[:80],
                         "image": any(has_image(m) for m in users),
                         "tool_result": has_tool_result})
        def chunk(delta, finish=None):
            c = {"id": "chatcmpl-mock", "object": "chat.completion.chunk",
                 "created": 1, "model": model,
                 "choices": [{"index": 0, "delta": delta,
                              "finish_reason": finish}]}
            if finish:
                c["usage"] = {"prompt_tokens": 10,
                              "completion_tokens": 5,
                              "total_tokens": 15}
            return "data: " + json.dumps(c) + "\n\n"
        def tool_stream(name, args):
            return "".join([
                chunk({"role": "assistant", "tool_calls": [
                    {"index": 0, "id": "call_1", "type": "function",
                     "function": {"name": name, "arguments": ""}}]}),
                chunk({"tool_calls": [
                    {"index": 0,
                     "function": {"arguments": json.dumps(args)}}]}),
                chunk({}, "tool_calls"),
                "data: [DONE]\n\n"])
        def text_stream(text):
            return "".join([
                chunk({"role": "assistant", "content": text}),
                chunk({}, "stop"),
                "data: [DONE]\n\n"])
        if not has_tool_result and "run bash touch" in last_user:
            raw = tool_stream("shell", {
                "command": "touch " + os.path.join(PROJ, "perm-accepted.txt"),
                "description": "touch marker"})
        elif has_tool_result:
            raw = text_stream("bash turn settled")
        else:
            raw = text_stream("reply to " + last_user.strip())
        raw = raw.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        raw = json.dumps({"object": "list", "data": [
            {"id": "subq-savant-1.5", "object": "model"}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)


class WS:
    """Minimal RFC6455 client: masked text frames out,
    (possibly fragmented) text frames in."""
    def __init__(self, port, path):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=30)
        key = base64.b64encode(os.urandom(16)).decode()
        req = (f"GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n"
               "Upgrade: websocket\r\nConnection: Upgrade\r\n"
               f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n")
        self.sock.sendall(req.encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise RuntimeError("ws handshake closed")
            buf += chunk
        head, self.buf = buf.split(b"\r\n\r\n", 1)
        if b" 101" not in head.split(b"\r\n")[0]:
            raise RuntimeError("ws handshake failed: " + head.decode("utf-8", "replace"))
        self.envelopes = []
        self.lock = threading.Lock()
        self.alive = True
        threading.Thread(target=self._reader, daemon=True).start()

    def _read_exact(self, n):
        while len(self.buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise EOFError
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def _reader(self):
        frag = b""
        try:
            while True:
                b1, b2 = self._read_exact(2)
                fin, opcode = b1 & 0x80, b1 & 0x0F
                length = b2 & 0x7F
                if length == 126:
                    length = struct.unpack(">H", self._read_exact(2))[0]
                elif length == 127:
                    length = struct.unpack(">Q", self._read_exact(8))[0]
                if b2 & 0x80:
                    mask = self._read_exact(4)
                    payload = bytes(c ^ mask[i % 4] for i, c in
                                    enumerate(self._read_exact(length)))
                else:
                    payload = self._read_exact(length)
                if opcode == 9:  # ping -> pong
                    self._send_frame(0xA, payload)
                    continue
                if opcode == 8:
                    break
                frag += payload
                if fin:
                    try:
                        env = json.loads(frag.decode("utf-8", "replace"))
                    except Exception:
                        env = {"type": "unparsed"}
                    frag = b""
                    with self.lock:
                        self.envelopes.append(env)
        except Exception:
            pass
        self.alive = False

    def _send_frame(self, opcode, payload):
        mask = os.urandom(4)
        header = bytes([0x80 | opcode])
        if len(payload) < 126:
            header += bytes([0x80 | len(payload)])
        elif len(payload) < 65536:
            header += bytes([0x80 | 126]) + struct.pack(">H", len(payload))
        else:
            header += bytes([0x80 | 127]) + struct.pack(">Q", len(payload))
        masked = bytes(c ^ mask[i % 4] for i, c in enumerate(payload))
        self.sock.sendall(header + mask + masked)

    def send(self, obj):
        self._send_frame(1, json.dumps(obj).encode())

    def wait_for(self, pred, timeout=60, desc=""):
        deadline = time.time() + timeout
        seen = 0
        while time.time() < deadline:
            with self.lock:
                envs = list(self.envelopes)
            for env in envs[seen:]:
                if pred(env):
                    return env
            seen = len(envs)
            # rescan all each round: pred may match earlier
            for env in envs:
                if pred(env):
                    return env
            time.sleep(0.2)
        methods = [e.get("type") + ":" +
                   str(e.get("message", {}).get("method", ""))
                   for e in envs]
        raise RuntimeError(f"timeout waiting for {desc}; methods="
                           + json.dumps(methods)
                           + " mock=" + json.dumps(MOCK_LOG))

    def rpc(self, rid, method, params, timeout=60):
        self.send({"type": "rpc", "id": rid, "method": method,
                   "params": params})
        env = self.wait_for(
            lambda e: e.get("type") in ("rpc.result", "rpc.error")
            and e.get("id") == rid, timeout, method)
        if env.get("type") == "rpc.error":
            raise RuntimeError(method + " rpc error: " + json.dumps(env)[:500])
        return env.get("result")


def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]; s.close(); return port


def main():
    global PROJ
    binary = os.path.abspath(sys.argv[1])
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    asset = os.path.join(repo, "plugins/cxu/web/assets/index.html")
    backend = os.path.join(repo, "plugins/cxu/web-backend")
    if not os.path.exists(backend):
        print("missing cxu web-backend binary (build plugins/cxu first)")
        return 1
    mock = ThreadingHTTPServer(("127.0.0.1", 0), Mock)
    mock_port = mock.server_address[1]
    threading.Thread(target=mock.serve_forever, daemon=True).start()
    tmp = tempfile.mkdtemp(prefix="cxu-attach-perm-")
    home = os.path.join(tmp, "home")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest)
    proj = os.path.join(tmp, "proj"); os.makedirs(proj)
    PROJ = proj
    shutil.copy(asset, os.path.join(dest, "index.html"))
    shutil.copy(backend, os.path.join(cfg, "plugins/cxu/web-backend"))
    os.chmod(os.path.join(cfg, "plugins/cxu/web-backend"), 0o755)
    port = free_port()
    token = "attach-perm-token-1234567890"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    base = f"http://127.0.0.1:{mock_port}/v1"
    with open(os.path.join(cfg, "cxu.json"), "w") as f:
        json.dump({"providers": [{
            "id": "subq", "name": "subq", "kind": "responsesRelay",
            "baseUrl": base, "defaultModel": "subq-savant-1.5",
            "nativeModels": ["subq-savant-1.5"],
            "modelAliases": [],
            "groups": [{"id": "default", "name": "default", "kind": "text",
                        "status": "enabled", "groupRatio": 1,
                        "keys": ["sk-seeded"],
                        "models": ["subq-savant-1.5"],
                        "responseProtocol": "openai",
                        "authType": "inherit", "credentialMode": "group"}],
            "createdAt": 1, "updatedAt": 1}]}, f)
    with open(os.path.join(cfg, "opencode.json"), "w") as f:
        json.dump({"$schema": "https://opencode.ai/config.json",
                   "provider": {"cxu-4-subq-default": {
                       "npm": "@ai-sdk/openai-compatible",
                       "name": "subq / default",
                       "options": {"baseURL": base, "apiKey": "sk-seeded"},
                       "models": {"subq-savant-1.5": {"name": "subq-savant-1.5"}}}}}, f)
    env = dict(os.environ, HOME=home, OPENCODE_SERVER_PASSWORD="composer-pass",
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    benv = dict(env, PLUGIN_WEB_HOST_PORT=str(port),
                PLUGIN_WEB_PARENT_PID=str(os.getpid()))
    backend_log = open(os.path.join(tmp, "backend.log"), "wb")
    backend_proc = subprocess.Popen(
        [os.path.join(cfg, "plugins/cxu/web-backend")],
        cwd=proj, env=benv, stdout=backend_log,
        stderr=subprocess.STDOUT)
    proc = subprocess.Popen([binary, "serve", "--port", str(port)],
                            cwd=proj, env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    try:
        for _ in range(80):
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{port}/cxu-web",
                                       timeout=2)
                break
            except urllib.error.HTTPError:
                break
            except Exception:
                time.sleep(0.5)
        else:
            print("serve did not come up"); return 1

        # 1. multipart attachment upload (composer shape)
        # a real 2x2 RGB PNG (ococ decodes attachments on
        # admission; a truncated fixture would fail the turn)
        import zlib
        def png_chunk(tag, data):
            c = struct.pack(">I", len(data)) + tag + data
            return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        raw_scan = b"\x00\xff\x00\x00\x00\xff\x00" * 2
        png = (b"\x89PNG\r\n\x1a\n"
               + png_chunk(b"IHDR", struct.pack(">IIBBBBB", 2, 2, 8, 2, 0, 0, 0))
               + png_chunk(b"IDAT", zlib.compress(raw_scan))
               + png_chunk(b"IEND", b""))
        boundary = "----WebKitFormBoundaryAttachPerm"
        body = (f"--{boundary}\r\n"
                'Content-Disposition: form-data; name="file"; '
                'filename="clipboard.png"\r\n'
                "Content-Type: image/png\r\n\r\n").encode() + png + \
               (f"\r\n--{boundary}\r\n"
                'Content-Disposition: form-data; name="cwd"\r\n\r\n'
                f"{proj}\r\n--{boundary}--\r\n").encode()
        req = urllib.request.Request(
            f"http://127.0.0.1:{port}/api/attachments/upload",
            method="POST", data=body,
            headers={"x-codex-ui-token": token,
                     "Content-Type": f"multipart/form-data; boundary={boundary}"})
        with urllib.request.urlopen(req, timeout=15) as r:
            up = json.loads(r.read())
            assert r.status == 200, up
        path = up["path"]
        assert up["mediaType"] == "image/png", up
        assert up["size"] == len(png), up
        assert "cxu-web-uploads" in path, path
        with open(path, "rb") as f:
            assert f.read() == png, "uploaded bytes differ"
        print("UPLOAD OK", path)

        # terminal paste shape: same route, clipboard.<ext> name
        body2 = (f"--{boundary}\r\n"
                 'Content-Disposition: form-data; name="file"; '
                 'filename="clipboard.png"\r\n'
                 "Content-Type: image/png\r\n\r\n").encode() + png + \
                f"\r\n--{boundary}--\r\n".encode()
        req = urllib.request.Request(
            f"http://127.0.0.1:{port}/api/attachments/upload",
            method="POST", data=body2,
            headers={"x-codex-ui-token": token,
                     "Content-Type": f"multipart/form-data; boundary={boundary}"})
        with urllib.request.urlopen(req, timeout=15) as r:
            up2 = json.loads(r.read())
        assert os.path.isfile(up2["path"]) and up2["path"] != path, up2
        print("TERMINAL UPLOAD OK", up2["path"])

        # raw host SSE tap (diagnostic: are events published?)
        sse_types = []
        try:
            with open(os.path.join(cfg, "plugin-web/cxu.json")) as f:
                registry = json.load(f)
            sse = socket.create_connection(("127.0.0.1", port), timeout=5)
            sse.sendall((f"GET /api/event HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n"
                         f"x-plugin-web-dispatch: {registry.get('secret','')}\r\n"
                         "Accept: text/event-stream\r\n"
                         "Connection: close\r\n\r\n").encode())
            def sse_reader():
                buf = b""
                try:
                    while True:
                        chunk = sse.recv(65536)
                        if not chunk:
                            break
                        buf += chunk
                        while b"\n" in buf:
                            line, buf = buf.split(b"\n", 1)
                            line = line.strip()
                            if line.startswith(b"data:"):
                                try:
                                    ev = json.loads(line[5:])
                                    sse_types.append(ev.get("type"))
                                except Exception:
                                    pass
                except Exception:
                    pass
            threading.Thread(target=sse_reader, daemon=True).start()
        except Exception as e:
            print("SSE TAP ERR", e)

        # 2. WS thread + turn with localImage under workspaceAsk
        ws = WS(port, f"/cxu-web/ws?token={token}")
        thread = ws.rpc("r1", "thread/start", {
            "cwd": proj, "sandbox": "workspace-write",
            "approvalPolicy": "on-request",
            "model": "subq-savant-1.5",
            "providerId": "subq", "modelProvider": "subq", "groupId": "default"})
        thread_id = thread["thread"]["id"]
        print("THREAD", thread_id)
        ws.send({"type": "thread.watch", "threadId": thread_id})
        turn = ws.rpc("r2", "turn/start", {
            "threadId": thread_id, "cwd": proj,
            "approvalPolicy": "on-request",
            "sandboxPolicy": {"type": "workspaceWrite",
                              "writableRoots": [proj],
                              "networkAccess": False},
            "model": "subq-savant-1.5",
            "providerId": "subq", "modelProvider": "subq", "groupId": "default",
            "input": [
                {"type": "text", "text": "describe attached image",
                 "text_elements": []},
                {"type": "localImage", "path": path, "detail": "auto"}]})
        print("TURN", json.dumps(turn)[:200])
        try:
            ws.wait_for(lambda e: e.get("type") == "codex.notification"
                        and e.get("message", {}).get("method") == "turn/completed",
                        60, "image turn completed")
        except RuntimeError:
            auth = base64.b64encode(b"opencode:composer-pass").decode()
            req = urllib.request.Request(
                f"http://127.0.0.1:{port}/api/session/{thread_id}/message",
                headers={"Authorization": "Basic " + auth})
            try:
                with urllib.request.urlopen(req, timeout=10) as r:
                    print("SESSION MESSAGES", r.read().decode()[:3000])
            except Exception as e:
                print("SESSION MESSAGES ERR", e)
            try:
                with open(os.path.join(cfg, "plugin-web/cxu.json")) as f:
                    registry = json.load(f)
                print("REGISTRY keys", sorted(registry.keys()),
                      "upstreamPort", registry.get("upstreamPort"))
                s = socket.create_connection(("127.0.0.1", port), timeout=5)
                s.sendall((f"GET /api/event HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n"
                           f"x-plugin-web-dispatch: {registry.get('secret','')}\r\n"
                           "Accept: text/event-stream\r\n"
                           "Connection: close\r\n\r\n").encode())
                s.settimeout(3)
                print("EVENT STREAM HEAD", s.recv(2000))
                s.close()
            except Exception as e:
                print("EVENT STREAM ERR", e)
            print("SSE TAP TYPES", sse_types)
            backend_log.flush()
            with open(os.path.join(tmp, "backend.log")) as f:
                print("BACKEND LOG", f.read()[-8000:])
            raise
        assert any(m["image"] for m in MOCK_LOG), \
            "mock upstream never saw the image: " + json.dumps(MOCK_LOG)
        print("IMAGE TURN OK mock saw image")

        # 3. permission ask: decline, then accept
        marker = os.path.join(proj, "perm-accepted.txt")
        for decision, expect_file in (("decline", False),
                                      ("accept", True)):
            before = len(ws.envelopes)
            ws.rpc("r-" + decision, "turn/start", {
                "threadId": thread_id, "cwd": proj,
                "approvalPolicy": "on-request",
                "sandboxPolicy": {"type": "workspaceWrite",
                                  "writableRoots": [proj],
                                  "networkAccess": False},
                "model": "subq-savant-1.5",
                "providerId": "subq", "modelProvider": "subq", "groupId": "default",
                "input": [{"type": "text",
                           "text": "run bash touch please",
                           "text_elements": []}]})
            card = ws.wait_for(
                lambda e: e.get("type") == "codex.serverRequest"
                and "requestApproval" in e.get("message", {}).get("method", ""),
                90, "approval card " + decision)
            # only accept a card minted after this turn started
            deadline = time.time() + 90
            while ws.envelopes.index(card) < before:
                if time.time() > deadline:
                    raise RuntimeError("stale approval card only")
                time.sleep(0.3)
                with ws.lock:
                    fresh = [e for e in ws.envelopes[before:]
                             if e.get("type") == "codex.serverRequest"]
                if fresh:
                    card = fresh[-1]
            msg = card["message"]
            print("CARD", decision, msg["method"],
                  json.dumps(msg.get("params"))[:240])
            assert "touch" in json.dumps(msg.get("params")), msg
            ws.send({"type": "serverResponse",
                     "requestId": msg["id"],
                     "result": {"decision": decision}})
            ws.wait_for(
                lambda e: e.get("type") == "codex.notification"
                and e.get("message", {}).get("method") == "serverRequest/resolved"
                and e.get("message", {}).get("params", {}).get("requestId") == msg["id"],
                60, "resolved " + decision)
            # turn settles after the reply
            deadline = time.time() + 90
            while time.time() < deadline:
                with ws.lock:
                    done = [e for e in ws.envelopes[before:]
                            if e.get("type") == "codex.notification"
                            and e.get("message", {}).get("method")
                            in ("turn/completed", "turn/interrupted")]
                if done:
                    break
                time.sleep(0.3)
            else:
                raise RuntimeError("turn did not settle after " + decision)
            time.sleep(1)
            assert os.path.exists(marker) == expect_file, \
                f"after {decision}: marker exists={os.path.exists(marker)}"
            print("PERM", decision, "OK marker=", expect_file)
        print("mock requests:", MOCK_LOG)
        print("FLOW OK attach+perm (serve live, no chromium)")
        return 0
    finally:
        proc.terminate(); backend_proc.terminate()
        shutil.rmtree(tmp, ignore_errors=True)
        for p in (proc, backend_proc):
            try: p.wait(timeout=5)
            except Exception: p.kill()


if __name__ == "__main__":
    sys.exit(main())
