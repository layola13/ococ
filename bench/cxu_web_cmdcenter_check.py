#!/usr/bin/env python3
"""cxu-web Command Center external CLI dispatch live check.

Real serve + real cxu plugin (server part spawns the
web-backend process) + mock external CLI binaries on PATH
+ mock setting-assistant upstream (127.0.0.1
chat/completions returning structured actions). No
Chromium: the HTTP surfaces the copied front-end uses are
exercised directly.

Covers: assistant create_thread to codex (mock) really
executes and returns to board/inbox; race codex vs
uninstalled agy (explicit not-installed, no fake success);
group member on codex replies in the timeline; group
member on uninstalled agy errors explicitly in the
timeline; group residuals: empty group 409, canBroadcast
server gate (unauthorized @all 403, unknown sender 404,
unknown @name 400), requestId replay returns the same
message without a second delivery.

Usage: python3 bench/cxu_web_cmdcenter_check.py <opencode>
       (cxu plugin must be built: plugins/cxu/build.sh)
"""
import json, os, shutil, socket, subprocess, sys, tempfile, threading, time
import urllib.request, urllib.error
from http.server import BaseHTTPRequestHandler, HTTPServer

def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]; s.close(); return port

PROJ = None  # set in main; mock upstream embeds it in actions

class MockUpstream(BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_POST(self):
        length = int(self.headers.get("content-length") or 0)
        self.rfile.read(length)
        reply = json.dumps({
            "reply": "已派工 codex，并赛马 agy。",
            "actions": [
                {"action": "create_thread", "cliBackend": "codex",
                 "model": "mock-model", "cwd": PROJ,
                 "prompt": "live job"},
                {"action": "race_threads", "prompt": "race job",
                 "timeoutSec": 30,
                 "candidates": [
                     {"cliBackend": "codex", "cwd": PROJ},
                     {"cliBackend": "agy", "cwd": PROJ}]}]})
        body = json.dumps({"choices": [{"message": {
            "role": "assistant", "content": reply}}]}).encode()
        self.send_response(200)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers(); self.wfile.write(body)

def main():
    global PROJ
    binary = os.path.abspath(sys.argv[1])
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    plugin_src = os.path.join(repo, "plugins/cxu")
    for name in ("server", "web-backend"):
        if not os.path.isfile(os.path.join(plugin_src, name)):
            print(f"missing {plugin_src}/{name}; run plugins/cxu/build.sh")
            return 1
    tmp = tempfile.mkdtemp(prefix="cxu-cmdcenter-")
    home = os.path.join(tmp, "home"); proj = os.path.join(tmp, "proj")
    PROJ = proj
    cfg = os.path.join(home, ".config/opencode")
    plugdir = os.path.join(cfg, "plugins/cxu")
    os.makedirs(os.path.join(plugdir, "web/assets")); os.makedirs(proj)
    for name in ("server", "web-backend"):
        shutil.copy(os.path.join(plugin_src, name),
                    os.path.join(plugdir, name))
        os.chmod(os.path.join(plugdir, name), 0o755)
    shutil.copy(os.path.join(plugin_src, "web/assets/index.html"),
                os.path.join(plugdir, "web/assets/index.html"))
    # mock external CLI: codex installed, agy absent
    mockbin = os.path.join(tmp, "mockbin"); os.makedirs(mockbin)
    with open(os.path.join(mockbin, "codex"), "w") as f:
        f.write('#!/bin/sh\necho "mock-codex cwd=$(pwd) args=$*"\n')
    os.chmod(os.path.join(mockbin, "codex"), 0o755)
    mock_port = free_port()
    mock = HTTPServer(("127.0.0.1", mock_port), MockUpstream)
    threading.Thread(target=mock.serve_forever, daemon=True).start()
    with open(os.path.join(cfg, "cxu.json"), "w") as f:
        json.dump({"providers": [{"id": "mockrelay", "name": "Mock",
                    "baseUrl": f"http://127.0.0.1:{mock_port}/v1",
                    "apiKey": "mock-key",
                    "groups": [{"id": "g1", "name": "G1",
                                "models": ["mock-model"],
                                "keys": ["mock-key"]}]}]}, f)
    port = free_port(); token = "cmdcenter-check-token-1234"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    env = dict(os.environ, HOME=home,
               PATH=mockbin + ":/usr/bin:/bin",
               OPENCODE_SERVER_PASSWORD="cmdcenter-check",
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    proc = subprocess.Popen([binary, "serve", "--port", str(port)],
                            cwd=proj, env=env,
                            stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    base = f"http://127.0.0.1:{port}"
    def api(method, path, body=None):
        req = urllib.request.Request(
            base + path, method=method,
            data=json.dumps(body).encode() if body is not None else None,
            headers={"content-type": "application/json",
                     "x-codex-ui-token": token})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return r.status, json.loads(r.read() or b"{}")
        except urllib.error.HTTPError as e:
            return e.code, json.loads(e.read() or b"{}")
    def poll(path, needle, tries=60):
        body = ""
        for _ in range(tries):
            _, data = api("GET", path)
            body = json.dumps(data)
            if needle in body:
                return body
            time.sleep(0.5)
        return body
    try:
        for _ in range(60):
            try:
                urllib.request.urlopen(base + "/cxu-web", timeout=2)
                break
            except urllib.error.HTTPError:
                break
            except Exception:
                time.sleep(0.5)
        else:
            print("serve did not come up"); return 1
        # web-backend registers asynchronously via plugin
        orch = poll("/api/codex/orchestration/status", "dispatches")
        assert "dispatches" in orch, orch[:500]
        status, assistant = api(
            "POST", "/api/codex/setting-assistant/chat",
            {"messages": [{"role": "user",
                           "content": "派 codex 干活，再和 agy 赛马"}]})
        text = json.dumps(assistant)
        print("assistant:", text[:800])
        assert status == 200, text
        assert "create_thread" in text and "ext-codex" in text, text
        assert "not installed" in text, text  # agy race leg
        orch = poll("/api/codex/orchestration/status", "mock-codex")
        assert "mock-codex" in orch, orch[:1000]
        assert '"authorBackend": "codex"' in orch, orch[:1000]
        assert "live job" in orch, orch[:1000]  # board/inbox body
        # group residuals: empty group cannot be addressed
        status, resp = api(
            "POST", "/api/codex/command-center/group/messages",
            {"text": "有人吗"})
        assert status == 409, (status, resp)
        assert "Add at least one CLI conversation" in \
            json.dumps(resp), resp
        # group: external codex member replies in timeline
        status, member = api(
            "POST", "/api/codex/command-center/group/members",
            {"threadId": "", "name": "乙", "cwd": proj,
             "model": "mock-model", "cliBackend": "codex"})
        assert status == 200, member
        member_id = member["data"]["id"]
        # canBroadcast gate: 乙 has no broadcast permission
        status, resp = api(
            "POST", "/api/codex/command-center/group/messages",
            {"senderMemberId": member_id, "text": "@all 干活"})
        assert status == 403, (status, resp)
        status, resp = api(
            "POST", "/api/codex/command-center/group/messages",
            {"senderMemberId": "member-nope", "text": "@乙 干活"})
        assert status == 404, (status, resp)
        status, resp = api(
            "POST", "/api/codex/command-center/group/messages",
            {"text": "@nobody 干活"})
        assert status == 400, (status, resp)
        # requestId idempotency: replay, same id, one delivery
        status, first = api(
            "POST", "/api/codex/command-center/group/messages",
            {"requestId": "bench-dup-1", "text": "@乙 干活"})
        assert status == 200, first
        assert first["data"]["message"]["id"] == "bench-dup-1", first
        # deliveries seeded queued per recipient, original shape
        seeded = first["data"]["message"]["deliveries"]
        assert len(seeded) == 1, seeded
        assert seeded[0]["memberId"] == member_id, seeded
        assert seeded[0]["status"] == "queued", seeded
        assert seeded[0]["turnId"] is None, seeded
        assert seeded[0]["error"] is None, seeded
        status, replay = api(
            "POST", "/api/codex/command-center/group/messages",
            {"requestId": "bench-dup-1", "text": "@乙 干活"})
        assert status == 200, replay
        assert replay["data"]["message"]["id"] == "bench-dup-1", replay
        group = poll("/api/codex/command-center/group", "mock-codex")
        assert "mock-codex" in group, group[:1000]
        time.sleep(1.5)  # a duplicate delivery would land by now
        _, snapshot = api("GET", "/api/codex/command-center/group")
        messages = snapshot["data"]["messages"]
        assert sum(1 for m in messages
                   if m["id"] == "bench-dup-1") == 1, messages
        assert sum(1 for m in messages
                   if m["senderType"] == "member"
                   and "mock-codex" in m["text"]) == 1, messages
        # delivery settled completed with the external thread id
        dup = next(m for m in messages if m["id"] == "bench-dup-1")
        assert dup["status"] == "completed", dup
        assert len(dup["deliveries"]) == 1, dup
        delivery = dup["deliveries"][0]
        assert delivery["memberId"] == member_id, delivery
        assert delivery["status"] == "completed", delivery
        assert delivery["turnId"], delivery
        assert delivery["error"] is None, delivery
        # group: uninstalled agy member errors explicitly
        status, _ = api("POST", "/api/codex/command-center/group/members",
                        {"threadId": "ext-agy-1", "name": "丙",
                         "cwd": proj, "model": "", "cliBackend": "agy"})
        assert status == 200
        status, _ = api("POST", "/api/codex/command-center/group/messages",
                        {"text": "@丙 干活"})
        assert status == 200
        group = poll("/api/codex/command-center/group", "not installed")
        assert "not installed" in group, group[:1000]
        # uninstalled delivery settled failed with error text
        deadline = time.time() + 10
        while True:
            _, snapshot = api("GET", "/api/codex/command-center/group")
            failed = [m for m in snapshot["data"]["messages"]
                      if m["deliveries"]
                      and m["deliveries"][0]["status"] == "failed"]
            if failed or time.time() > deadline:
                break
            time.sleep(0.3)
        assert failed, snapshot["data"]["messages"]
        assert failed[-1]["status"] == "failed", failed[-1]
        assert "not installed" in (
            failed[-1]["deliveries"][0]["error"] or ""), failed[-1]
        print("CMDCENTER OK (serve live, mock CLI, no chromium)")
        return 0
    finally:
        proc.terminate()
        try: proc.wait(timeout=5)
        except Exception: proc.kill()
        mock.shutdown()

if __name__ == "__main__":
    sys.exit(main())
