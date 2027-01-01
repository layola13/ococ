#!/usr/bin/env python3
"""cxu-web Command Center section 3 live check (no Chromium).

Real serve + mock 127.0.0.1 upstream. The mock answers the
setting assistant with structured actions keyed by the user
message, so schedule_task / cancel_schedule / chain_threads /
open_preview / cancel_watch run end to end through the real
assistant HTTP surface; a raw WebSocket client receives the
openPreview notification; a serve restart proves schedule
persistence (overdue one-shot fires on boot).

Usage: python3 bench/cxu_web_cmdcenter3_check.py <opencode>
"""
import base64, hashlib, json, os, re, shutil, socket, struct
import subprocess, sys, tempfile, threading, time
import urllib.request, urllib.error
from http.server import BaseHTTPRequestHandler, HTTPServer

ACTIONS = {}
MOCK_PATHS = []


def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]; s.close(); return port


class MockUpstream(BaseHTTPRequestHandler):
    def log_message(self, *args): pass

    def do_POST(self):
        length = int(self.headers.get("content-length") or 0)
        payload = json.loads(self.rfile.read(length) or b"{}")
        MOCK_PATHS.append((self.path, sorted(payload.keys())))
        messages = payload.get("messages") or []
        last_user = ""
        for message in messages:
            if message.get("role") == "user":
                last_user = message.get("content") or ""
        all_text = json.dumps(messages)
        if last_user in ACTIONS:
            content = json.dumps(
                {"reply": "ok", "actions": ACTIONS[last_user]})
        elif "continue: upstream output v2" in all_text:
            content = "chain received upstream output v2"
        elif "upstream work" in all_text:
            content = "upstream output v2"
        elif "scheduled hello" in all_text:
            content = "scheduled turn done"
        else:
            content = "mock reply"
        if payload.get("stream"):
            model = payload.get("model", "mock-model")
            chunks = [
                {"id": "chatcmpl-mock",
                 "object": "chat.completion.chunk",
                 "created": 1, "model": model,
                 "choices": [{"index": 0,
                              "delta": {"role": "assistant",
                                        "content": content},
                              "finish_reason": None}]},
                {"id": "chatcmpl-mock",
                 "object": "chat.completion.chunk",
                 "created": 1, "model": model,
                 "choices": [{"index": 0, "delta": {},
                              "finish_reason": "stop"}],
                 "usage": {"prompt_tokens": 10,
                           "completion_tokens": 5,
                           "total_tokens": 15}},
            ]
            body = b"".join(
                b"data: " + json.dumps(chunk).encode() + b"\n\n"
                for chunk in chunks) + b"data: [DONE]\n\n"
            self.send_response(200)
            self.send_header("content-type", "text/event-stream")
            self.send_header("content-length", str(len(body)))
            self.end_headers(); self.wfile.write(body)
            return
        body = json.dumps({"choices": [{"message": {
            "role": "assistant", "content": content}}]}).encode()
        self.send_response(200)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers(); self.wfile.write(body)


class WsClient:
    """Minimal RFC6455 client: handshake, send text, collect."""

    def __init__(self, port, token):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=10)
        key = base64.b64encode(os.urandom(16)).decode()
        self.sock.sendall((
            f"GET /cxu-web/ws?token={token} HTTP/1.1\r\n"
            f"Host: 127.0.0.1:{port}\r\nUpgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
        ).encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise RuntimeError("ws handshake closed: " + buf.decode(errors="replace"))
            buf += chunk
        head, self.buf = buf.split(b"\r\n\r\n", 1)
        if b"101" not in head.split(b"\r\n")[0]:
            raise RuntimeError("ws handshake failed: " + head.decode(errors="replace"))
        self.messages = []
        self.lock = threading.Lock()
        threading.Thread(target=self._read, daemon=True).start()

    def _read_exact(self, count):
        while len(self.buf) < count:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise EOFError
            self.buf += chunk
        out, self.buf = self.buf[:count], self.buf[count:]
        return out

    def _read(self):
        try:
            while True:
                first, second = self._read_exact(2)
                length = second & 0x7F
                if length == 126:
                    length = struct.unpack(">H", self._read_exact(2))[0]
                elif length == 127:
                    length = struct.unpack(">Q", self._read_exact(8))[0]
                payload = self._read_exact(length) if length else b""
                if first & 0x0F == 1:
                    with self.lock:
                        self.messages.append(payload.decode(errors="replace"))
        except Exception:
            pass

    def send_text(self, text):
        data = text.encode()
        mask = os.urandom(4)
        header = bytearray([0x81])
        if len(data) < 126:
            header.append(0x80 | len(data))
        elif len(data) < 65536:
            header.append(0x80 | 126)
            header += struct.pack(">H", len(data))
        else:
            header.append(0x80 | 127)
            header += struct.pack(">Q", len(data))
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(data))
        self.sock.sendall(bytes(header) + mask + masked)

    def seen(self, needle):
        with self.lock:
            return any(needle in message for message in self.messages)


def main():
    binary = os.path.abspath(sys.argv[1])
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    asset = os.path.join(repo, "plugins/cxu/web/assets/index.html")
    tmp = tempfile.mkdtemp(prefix="cxu-cmd3-")
    home = os.path.join(tmp, "home"); proj = os.path.join(tmp, "proj")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest); os.makedirs(proj)
    if os.path.exists(asset):
        shutil.copy(asset, os.path.join(dest, "index.html"))
    backend = os.path.join(repo, "plugins/cxu/web-backend")
    if not os.path.exists(backend):
        print("missing cxu web-backend binary (build plugins/cxu first)")
        return 1
    shutil.copy(backend, os.path.join(cfg, "plugins/cxu/web-backend"))
    os.chmod(os.path.join(cfg, "plugins/cxu/web-backend"), 0o755)
    # relay sync shells out to the cxu plugin binary beside
    # web-backend; install the whole package like package.sh
    for part in ("server", "tui", "frontend", "cxu"):
        source = os.path.join(repo, "plugins/cxu", part)
        if os.path.exists(source):
            shutil.copy(source, os.path.join(cfg, "plugins/cxu", part))
            os.chmod(os.path.join(cfg, "plugins/cxu", part), 0o755)
    report = os.path.join(proj, "report.md")
    with open(report, "w") as f:
        f.write("# report\n")
    mock_port = free_port()
    mock = HTTPServer(("127.0.0.1", mock_port), MockUpstream)
    threading.Thread(target=mock.serve_forever, daemon=True).start()
    # relay is created through relay-settings below so it
    # hot-syncs into ococ providers (a bare cxu.json entry
    # has no route and turns fail provider.no-route)
    port = free_port(); token = "cmd3-check-token-123456"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    # sqrequest is discovered beside the executable / PATH;
    # stage it so provider turns can reach the mock upstream
    bindir = os.path.join(tmp, "bin"); os.makedirs(bindir)
    sqrequest = os.path.join(repo, "_build/default/sqrequest/sqrequest.exe")
    if os.path.exists(sqrequest):
        shutil.copy(sqrequest, os.path.join(bindir, "sqrequest"))
        os.chmod(os.path.join(bindir, "sqrequest"), 0o755)
    env = dict(os.environ, HOME=home, OPENCODE_SERVER_PASSWORD="cmd3-pw",
               PATH=bindir + os.pathsep + os.environ.get("PATH", ""),
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    base = f"http://127.0.0.1:{port}"
    failures = []

    def check(label, condition):
        print(("OK  " if condition else "FAIL"), label)
        if not condition:
            failures.append(label)

    def api(method, path, body=None):
        request = urllib.request.Request(
            base + path, method=method,
            data=json.dumps(body).encode() if body is not None else None,
            headers={"content-type": "application/json",
                     "x-codex-ui-token": token})
        try:
            with urllib.request.urlopen(request, timeout=90) as response:
                return response.status, json.loads(response.read() or b"{}")
        except urllib.error.HTTPError as error:
            return error.code, json.loads(error.read() or b"{}")

    def assistant(keyword, actions):
        ACTIONS[keyword] = actions
        status, body = api("POST", "/api/codex/setting-assistant/chat",
                           {"messages": [{"role": "user",
                                           "content": keyword}]})
        return status, json.dumps(body)

    def wait_for(label, predicate, timeout=30):
        deadline = time.time() + timeout
        while time.time() < deadline:
            if predicate():
                return True
            time.sleep(0.5)
        print("timeout:", label)
        return False

    def start_serve():
        benv = dict(env, PLUGIN_WEB_HOST_PORT=str(port),
                    PLUGIN_WEB_PARENT_PID=str(os.getpid()))
        backend_proc = subprocess.Popen(
            [os.path.join(cfg, "plugins/cxu/web-backend")],
            cwd=proj, env=benv,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        proc = subprocess.Popen([binary, "serve", "--port", str(port)],
                                cwd=proj, env=env,
                                stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT)
        for _ in range(80):
            try:
                urllib.request.urlopen(base + "/cxu-web", timeout=2)
                return proc, backend_proc
            except urllib.error.HTTPError:
                return proc, backend_proc
            except Exception:
                time.sleep(0.5)
        raise RuntimeError("serve did not come up")

    proc, backend_proc = start_serve()
    try:
        status, relay_body = api("POST", "/api/codex/relay-settings", {
            "providerId": "mockrelay", "providerName": "Mock",
            "baseUrl": f"http://127.0.0.1:{mock_port}/v1",
            "apiKey": "mock-key",
            "groups": [{"groupId": "g1", "groupName": "G1",
                        "models": ["mock-model"],
                        "responseProtocol": "openai",
                        "apiKey": "mock-key"}]})
        check("relay created + synced", status in (200, 201))
        if status not in (200, 201):
            print("relay-settings:", status, json.dumps(relay_body)[:1000])
        route = {"cliBackend": "mini", "providerId": "mockrelay",
                 "groupId": "g1", "model": "mock-model"}
        # schedule_task one-shot fires into a fresh session
        _, text = assistant("SCHEDULE", [{
            "action": "schedule_task", "name": "live",
            "prompt": "scheduled hello", "delaySeconds": 2,
            "route": route}])
        check("schedule_task created", "scheduleTask=schedule-" in text)
        if "scheduleTask=schedule-" not in text:
            print("assistant response:", text[:1000])
        store = os.path.join(cfg, "command-schedules.json")
        check("schedule persisted", os.path.exists(store)
              and "scheduled hello" in open(store).read())
        check("schedule fired + run recorded", wait_for(
            "schedule fire",
            lambda: os.path.exists(store)
            and '"runCount":1' in open(store).read()
            and '"lastStatus":"success"' in open(store).read()))
        # cancel_schedule both forms
        _, text = assistant("SCHEDULE2", [{
            "action": "schedule_task", "name": "daily",
            "prompt": "daily job", "cron": "0 9 * * *",
            "route": route}])
        match = re.search(r"scheduleTask=(schedule-[^ \"}]+)", text)
        check("cron schedule created", bool(match))
        task_id = match.group(1) if match else "missing"
        _, text = assistant("CANCEL", [{
            "action": "cancel_schedule", "taskId": task_id}])
        check("cancel_schedule", f"schedule cancelled: {task_id}" in text)
        _, text = assistant("CANCEL2", [{
            "action": "cancel_schedule", "taskId": task_id}])
        check("cancel_schedule not found",
              f"schedule not found: {task_id}" in text)
        # chain_threads: A completes a new turn -> B receives it
        _, text_a = assistant("CREATE_A", [{
            "action": "create_thread", **route,
            "prompt": "first task"}])
        _, text_b = assistant("CREATE_B", [{
            "action": "create_thread", **route,
            "prompt": "waiting task"}])
        thread_a = re.search(r"thread=(ses_[^ \"}]+)", text_a)
        thread_b = re.search(r"thread=(ses_[^ \"}]+)", text_b)
        check("chain threads created", bool(thread_a and thread_b))
        thread_a, thread_b = thread_a.group(1), thread_b.group(1)
        def settled(thread):
            _, text = assistant("READ_" + thread, [{
                "action": "read_thread", "threadId": thread}])
            return "status=completed" in text
        check("first turns settled",
              wait_for("settle A", lambda: settled(thread_a), 60)
              and wait_for("settle B", lambda: settled(thread_b), 60))
        _, text = assistant("CHAIN", [{
            "action": "chain_threads", "fromThreadId": thread_a,
            "toThreadId": thread_b, "intervalSec": 10,
            "promptTemplate": "continue: {output}"}])
        check("chain created", f"chain {thread_a} -> {thread_b}" in text)
        time.sleep(2)  # baseline capture
        _, text = assistant("SEND_A", [{
            "action": "send_thread", "threadId": thread_a,
            "prompt": "upstream work", "timeoutSec": 60}])
        check("send_thread to A", "upstream output v2" in text)
        if "upstream output v2" not in text:
            print("send A response:", text[:1000])
            auth = base64.b64encode(b"opencode:cmd3-pw").decode()
            request = urllib.request.Request(
                base + f"/api/session/{thread_a}/message",
                headers={"authorization": "Basic " + auth})
            try:
                with urllib.request.urlopen(request, timeout=10) as r:
                    print("A messages:", r.read().decode()[:3000])
            except Exception as error:
                print("A messages fetch failed:", error)

        def b_received():
            _, text = assistant("READ_B", [{
                "action": "read_thread", "threadId": thread_b}])
            return "chain received upstream output v2" in text
        check("chain delivered to B", wait_for("chain", b_received, 40))
        # watch + cancel_watch both forms
        _, text = assistant("WATCH", [{
            "action": "watch_thread", "threadId": thread_a,
            "intervalSec": 30, "maxChecks": 5}])
        check("watch created", f"thread={thread_a} every=30s" in text)
        _, text = assistant("CANCEL_WATCH", [{
            "action": "cancel_watch", "threadId": thread_a}])
        check("cancel_watch", f"watch cancelled for {thread_a}" in text)
        _, text = assistant("CANCEL_WATCH2", [{
            "action": "cancel_watch", "threadId": thread_a}])
        check("cancel_watch no active",
              f"no active watch for {thread_a}" in text)
        # open_preview over a real WS connection
        ws = WsClient(port, token)
        ws.send_text(json.dumps({"type": "rpc", "id": 1,
                                 "method": "thread/list",
                                 "params": {"limit": 5}}))
        time.sleep(1)
        _, text = assistant("PREVIEW", [{
            "action": "open_preview", "path": report}])
        check("open_preview ok", '"status":"ok"' in text.replace(" ", ""))
        check("openPreview envelope received", wait_for(
            "openPreview",
            lambda: ws.seen("thread/settingAssistant/openPreview")
            and ws.seen(report), 10))
        _, text = assistant("PREVIEW_BAD", [{
            "action": "open_preview", "path": proj + "/x.txt"}])
        check("open_preview rejects txt",
              "unsupported preview format" in text)
        # persistence across restart: overdue one-shot fires on boot
        _, text = assistant("SCHEDULE3", [{
            "action": "schedule_task", "name": "restart",
            "prompt": "scheduled hello", "delaySeconds": 3,
            "route": route}])
        check("restart schedule created", "scheduleTask=" in text)
        proc.terminate(); proc.wait(timeout=10)
        backend_proc.terminate(); backend_proc.wait(timeout=10)
        time.sleep(4)
        proc, backend_proc = start_serve()
        check("overdue schedule fired after restart", wait_for(
            "restart fire",
            lambda: '"name":"restart"' in open(store).read()
            and open(store).read().count('"lastStatus":"success"') >= 2,
            40))
        if failures:
            print("store:", open(store).read()[:2000])
    finally:
        proc.terminate(); backend_proc.terminate()
        for process in (proc, backend_proc):
            try:
                process.wait(timeout=5)
            except Exception:
                process.kill()
        mock.shutdown()
    shutil.rmtree(tmp, ignore_errors=True)
    if failures:
        print("mock paths:", MOCK_PATHS[:12])
    print("CMD3 OK" if not failures else f"CMD3 FAIL {failures}")
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
