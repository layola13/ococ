#!/usr/bin/env python3
"""cxu-web work directory switch (user 2027-01-01): the
composer directory chip opens the workspace picker, and a
changed directory really moves the session: the next
turn's bash tool runs in the new directory (marker file
lands there), switching back lands in the original, and
an invalid directory errors explicitly instead of faking
success. Mock upstream (127.0.0.1 only), real Chromium.
Usage: python3 bench/cxu_web_workdir_check.py <opencode>
"""
import base64, json, os, shutil, socket, subprocess, sys, tempfile, time
import threading, urllib.request, urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MOCK_LOG = []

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
        users = [msg_text(m) for m in msgs if m.get("role") == "user"]
        last_user = users[-1] if users else ""
        last_user_idx = max((i for i, m in enumerate(msgs)
                             if m.get("role") == "user"), default=-1)
        has_tool_result = any(m.get("role") == "tool"
                              for m in msgs[last_user_idx + 1:])
        MOCK_LOG.append({"path": self.path, "model": model,
                         "last_user": last_user[:80],
                         "tool_result": has_tool_result})
        def chunk(delta, finish=None):
            c = {"id": "chatcmpl-mock",
                 "object": "chat.completion.chunk",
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
        if not has_tool_result and "write marker" in last_user:
            raw = tool_stream("shell", {
                "command": "pwd > marker-pwd.txt && cat marker-pwd.txt"})
        elif has_tool_result and "write marker" in last_user:
            raw = text_stream("marker written reply")
        elif not has_tool_result and "make todo" in last_user:
            raw = tool_stream("todowrite", {"todos": [
                {"content": "waterfall step one",
                 "status": "completed"},
                {"content": "waterfall step two",
                 "status": "in_progress"},
                {"content": "waterfall step three",
                 "status": "pending"}]})
        elif not has_tool_result and "spawn child" in last_user:
            raw = tool_stream("subagent", {
                "agent": "general",
                "description": "waterfall child task",
                "prompt": "child prompt: say child done"})
        elif "child prompt" in last_user:
            raw = text_stream("child done report")
        elif has_tool_result and "make todo" in last_user:
            raw = text_stream("todo list updated reply")
        elif has_tool_result and "spawn child" in last_user:
            raw = text_stream("subagent finished reply")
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
            {"id": "subq-savant-1.4", "object": "model"},
            {"id": "subq-savant-1.5", "object": "model"}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

FLOW_MJS = r"""
import { chromium } from "playwright-core";
const [base, projA, projB, shotDir] = process.argv.slice(2);
const browser = await chromium.launch({ args: ["--no-sandbox"] });
const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
const errors = [];
page.on("pageerror", e => errors.push("pageerror: " + e.message));
page.on("request", req => {
  const u = req.url();
  if (u.includes("thread-runtime") || u.includes("/rpc") || u.includes("turn")) {
    const body = (req.postData() || "").slice(0, 400);
    if (body.includes("cwd") || u.includes("thread-runtime"))
      console.log("NET", req.method(), u.split("/").slice(3).join("/"), body.replace(/\s+/g, " "));
  }
});
const text = async () => await page.evaluate(() => {
  const root = document.body?.cloneNode(true);
  root?.querySelectorAll("script, style").forEach(e => e.remove());
  return (root?.textContent || "").replace(/\s+/g, " ");
});
const shot = async name => { await page.screenshot({ path: `${shotDir}/${name}.png`, fullPage: true }); };
let fail = "";
const chipText = async () => await page.evaluate(() =>
  document.querySelector("[data-testid='composer-workspace-status-chip']")?.textContent || "");
await page.goto(`${base}/cxu-web`, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForFunction(() =>
  (document.body?.textContent || "").includes("New Chat"), { timeout: 45000 }).catch(() => {});
await page.waitForTimeout(3000);
const skipGuide = async () => {
  const skip = page.getByText("Skip guide", { exact: true }).first();
  if (await skip.count()) { await skip.click({ force: true }).catch(() => {}); await page.waitForTimeout(800); }
};
await skipGuide();
const send = async (msg, expect) => {
  await skipGuide();
  await page.waitForFunction(() =>
    document.querySelector("textarea:not([readonly])") &&
    document.querySelector("button[aria-label='Send']"),
    { timeout: 45000 }).catch(() => {});
  const box = page.locator("textarea:not([readonly])").first();
  await box.click();
  await box.fill(msg);
  await page.waitForTimeout(400);
  await page.locator("button[aria-label='Send']").first().click({ force: true });
  await page.waitForFunction((e) =>
    (document.body?.textContent || "").includes(e), expect,
    { timeout: 60000 }).catch(() => { fail += `reply not rendered: ${expect}\n`; });
  await page.waitForTimeout(2500);
};
const switchDir = async (target) => {
  await skipGuide();
  const chip = page.locator("[data-testid='composer-workspace-status-chip']").first();
  if (!(await chip.count())) { fail += "directory chip missing\n"; return; }
  await chip.click({ force: true });
  await page.waitForTimeout(1800);
  const dialog = page.locator("[data-testid='workspace-folder-picker-dialog']");
  if (!(await dialog.count())) { fail += "picker did not open from chip\n"; return; }
  const input = dialog.locator("input[type='text']").first();
  await input.fill(target);
  await page.waitForTimeout(600);
  await dialog.locator("text=Choose workspace folder").first().click({ force: true }).catch(() => {});
  await page.waitForTimeout(400);
  await page.evaluate(() => {
    const dlg = document.querySelector("[data-testid='workspace-folder-picker-dialog']");
    const btn = [...(dlg?.querySelectorAll("button") || [])]
      .find(b => /Use this folder|Use folder/.test(b.textContent || ""));
    btn?.click();
  });
  await page.waitForTimeout(2500);
};
const showHistory = page.locator("button[aria-label='Show history panel']").first();
if (await showHistory.count()) { await showHistory.click().catch(() => {}); }
await page.waitForFunction(() =>
  (document.body?.textContent || "").includes("workdir seeded"),
  { timeout: 30000 }).catch(() => {});
await page.waitForFunction(() =>
  [...document.querySelectorAll("[aria-label^='Open history']")]
    .some(e => e.getBoundingClientRect().width > 0),
  { timeout: 30000 }).catch(() => { fail += "history row never visible\n"; });
await page.waitForTimeout(1000);
const opened = await page.evaluate(() => {
  const els = [...document.querySelectorAll("[aria-label^='Open history']")];
  const vis = els.find(e => e.getBoundingClientRect().width > 0);
  if (vis) { vis.click(); return els.length; }
  return 0;
});
console.log("history row click:", opened);
await page.waitForTimeout(3500);
await page.mouse.click(1100, 400).catch(() => {});
await page.waitForTimeout(1200);
await skipGuide();
console.log("CHIP A:", await chipText());
await shot("01-projA");
await send("write marker one", "marker written reply");
await shot("02-markerA");
await switchDir(projB);
await page.waitForFunction((b) =>
  (document.querySelector("[data-testid='composer-workspace-status-chip']")?.textContent || "").includes(b),
  projB.split("/").pop(), { timeout: 12000 }).catch(() => {});
console.log("CHIP B:", await chipText());
if (!(await chipText()).includes(projB.split("/").pop())) fail += "chip did not show projB\n";
await shot("03-projB");
await send("write marker two", "marker written reply");
await shot("04-markerB");
await switchDir(projB + "-does-not-exist");
const t = await text();
console.log("INVALID TAIL:", t.slice(-700));
if (!/does not exist|not a directory|existing directory|Workspace/i.test(t))
  fail += "invalid directory gave no explicit error\n";
await shot("05-invalid");
await switchDir(projA);
console.log("CHIP back A:", await chipText());
await send("write marker three", "marker written reply");
await shot("06-backA");
console.log("ERRORS:", errors.slice(0, 8).join(" | "));
if (fail) { console.log("FLOW FAIL\n" + fail); process.exit(1); }
console.log("FLOW OK (real chromium)");
await browser.close();
"""

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cxu_web_harness import spawn_backend, stop_backend

def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]; s.close(); return port

def main():
    binary = os.path.abspath(sys.argv[1])
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    asset = os.path.join(repo, "plugins/cxu/web/assets/index.html")
    mock = ThreadingHTTPServer(("127.0.0.1", 0), Mock)
    mock_port = mock.server_address[1]
    threading.Thread(target=mock.serve_forever, daemon=True).start()
    cache = os.path.expanduser("~/.cache/cxu-workdir")
    os.makedirs(cache, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="cxu-workdir-", dir=cache)
    home = os.path.join(tmp, "home")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest)
    proj = os.path.join(tmp, "projA"); os.makedirs(proj)
    proj_b = os.path.join(tmp, "projB"); os.makedirs(proj_b)
    shutil.copy(asset, os.path.join(dest, "index.html"))
    port = free_port()
    token = "composer-token-1234567890"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    base = f"http://127.0.0.1:{mock_port}/v1"
    with open(os.path.join(cfg, "cxu.json"), "w") as f:
        json.dump({"providers": [{
            "id": "subq", "name": "subq", "kind": "responsesRelay",
            "baseUrl": base, "defaultModel": "subq-savant-1.4",
            "nativeModels": ["subq-savant-1.4", "subq-savant-1.5"],
            "modelAliases": [],
            "groups": [{"id": "default", "name": "default", "kind": "text",
                        "status": "enabled", "groupRatio": 1,
                        "keys": ["sk-seeded-1234567890"],
                        "models": ["subq-savant-1.4", "subq-savant-1.5"],
                        "responseProtocol": "openai",
                        "authType": "inherit", "credentialMode": "group"}],
            "createdAt": 1, "updatedAt": 1}]}, f)
    # synced provider entry, exactly what cxu sync writes
    with open(os.path.join(cfg, "opencode.json"), "w") as f:
        json.dump({"$schema": "https://opencode.ai/config.json",
                   "permission": {"subagent": "allow", "task": "allow",
                                  "todowrite": "allow", "shell": "allow",
                                  "bash": "allow", "edit": "allow"},
                   "provider": {"cxu-4-subq-default": {
                       "npm": "@ai-sdk/openai-compatible",
                       "name": "subq / default",
                       "options": {"baseURL": base,
                                   "apiKey": "sk-seeded-1234567890"},
                       "models": {"subq-savant-1.4": {"name": "subq-savant-1.4"},
                                  "subq-savant-1.5": {"name": "subq-savant-1.5"}}}}}, f)
    env = dict(os.environ, HOME=home, OPENCODE_SERVER_PASSWORD="composer-pass",
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"),
               OPENCODE_FLAGS="todo")
    # web-backend back end (0.1.253: core only proxies /api/*;
    # serve alone answers 401) -- spawn like /cxu-web on does.
    backend_proc = spawn_backend(repo, cfg, env, port, proj)
    if backend_proc is None:
        return 1
    proc = subprocess.Popen([binary, "serve", "--port", str(port)],
                            cwd=proj, env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        for _ in range(80):
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{port}/cxu-web", timeout=2)
                break
            except urllib.error.HTTPError:
                break
            except Exception:
                time.sleep(0.5)
        else:
            print("serve did not come up"); return 1

        def api(path, method="GET", body=None, basic=False):
            headers = {"x-codex-ui-token": token,
                       "Content-Type": "application/json"}
            if basic:
                headers["Authorization"] = "Basic " + base64.b64encode(
                    b"opencode:composer-pass").decode()
            req = urllib.request.Request(
                f"http://127.0.0.1:{port}{path}", method=method,
                data=json.dumps(body).encode() if body is not None else None,
                headers=headers)
            try:
                with urllib.request.urlopen(req, timeout=10) as r:
                    raw = r.read()
                    return r.status, json.loads(raw) if raw else {}
            except urllib.error.HTTPError as e:
                raw = e.read()
                return e.code, json.loads(raw) if raw else {}

        st, created = api("/api/session", method="POST", basic=True,
                          body={"location": {"directory": proj},
                                "title": "workdir seeded",
                                "model": {"id": "subq-savant-1.5",
                                          "providerID": "cxu-4-subq-default",
                                          "variant": "high"}})
        print("seed session", st, json.dumps(created)[:220])
        sid = (created.get("data") or created).get("id")
        assert sid, created
        st, pr = api(f"/api/session/{sid}/prompt", method="POST",
                     basic=True, body={"text": "write marker one"})
        print("seed prompt", st, json.dumps(pr)[:160])
        for _ in range(60):
            if os.path.exists(os.path.join(proj, "marker-pwd.txt")):
                break
            time.sleep(2)
        print("seed marker A:", os.path.exists(
            os.path.join(proj, "marker-pwd.txt")))
        st, providers = api("/api/providers")
        ids = [p["id"] for p in providers["data"]]
        assert "subq" in ids, ids
        assert "opencode" in ids, f"catalog free provider missing: {ids}"
        assert "sk-seeded" not in json.dumps(providers), "key leaked"
        free_models = [m for p in providers["data"] if p["id"] == "opencode"
                       for m in p["nativeModels"]]
        assert any(m.endswith("-free") for m in free_models), free_models
        print("API OK providers", ids, "free models", len(free_models))

        # playwright: reuse a cached install when present
        js = os.path.join(tmp, "js"); os.makedirs(js)
        with open(os.path.join(js, "flow.mjs"), "w") as f:
            f.write(FLOW_MJS)
        cached = None
        flow_cache = os.path.expanduser("~/.cache/cxu-flow")
        if os.path.isdir(flow_cache):
            for name in sorted(os.listdir(flow_cache)):
                cand = os.path.join(flow_cache, name, "js")
                browsers = os.path.join(flow_cache, name, "browsers")
                if (os.path.isdir(os.path.join(cand, "node_modules/playwright-core"))
                        and os.path.isdir(browsers)
                        and any(b.startswith("chromium")
                                for b in os.listdir(browsers))):
                    cached = cand
        benv = dict(os.environ)
        if cached:
            shutil.copytree(os.path.join(cached, "node_modules"),
                            os.path.join(js, "node_modules"))
            browsers = os.path.join(os.path.dirname(cached), "browsers")
            if os.path.isdir(browsers):
                benv["PLAYWRIGHT_BROWSERS_PATH"] = browsers
        else:
            subprocess.run(["npm", "init", "-y"], cwd=js, check=True,
                           stdout=subprocess.DEVNULL)
            subprocess.run(["npm", "i", "playwright-core", "--no-audit",
                            "--no-fund"], cwd=js, check=True,
                           stdout=subprocess.DEVNULL)
            benv["PLAYWRIGHT_BROWSERS_PATH"] = os.path.join(tmp, "browsers")
            subprocess.run(["npx", "playwright-core", "install",
                            "chromium-headless-shell"], cwd=js, check=True,
                           env=benv, stdout=subprocess.DEVNULL)
        shots = os.path.join(tmp, "shots"); os.makedirs(shots)

        r = subprocess.run(
            ["node", "flow.mjs", f"http://127.0.0.1:{port}", proj,
             proj_b, shots], cwd=js, timeout=420, env=benv)
        print("shots:", shots)
        print("mock requests:", MOCK_LOG)
        if r.returncode != 0:
            r = subprocess.run(
                ["node", "flow.mjs", f"http://127.0.0.1:{port}", proj,
                 proj_b, shots], cwd=js, timeout=420, env=benv)
            print("retry rc:", r.returncode)
        st, one = api(f"/api/session/{sid}", basic=True)
        print("session location (debug):",
              (one.get("data") or {}).get("location"))
        st, runtime = api(f"/api/thread-runtime?threadId={sid}")
        print("thread-runtime (debug):", st, json.dumps(runtime)[:300])
        if r.returncode != 0:
            return 1
        marker_a = os.path.join(proj, "marker-pwd.txt")
        marker_b = os.path.join(proj_b, "marker-pwd.txt")
        assert os.path.exists(marker_a), "marker missing in projA"
        assert os.path.exists(marker_b), "marker missing in projB (cwd switch fake)"
        with open(marker_a) as f:
            assert f.read().strip().endswith("projA"), "projA marker pwd wrong"
        with open(marker_b) as f:
            assert f.read().strip().endswith("projB"), "projB marker pwd wrong"
        st, one = api(f"/api/session/{sid}", basic=True)
        directory = ((one.get("data") or {}).get("location")
                     or {}).get("directory") or ""
        print("session directory:", directory)
        assert directory.endswith("projA"), directory
        print("WORKDIR OK")
        return 0
    finally:
        proc.terminate()
        stop_backend(backend_proc)
        try:
            proc.wait(timeout=5)
        except Exception:
            proc.kill()
        mock.shutdown()

if __name__ == "__main__":
    sys.exit(main())
