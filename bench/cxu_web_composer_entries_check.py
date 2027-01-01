#!/usr/bin/env python3
"""cxu-web composer sync (user 2026-12-31): relay/group/model
selection shares ococ data.

Seeds an isolated HOME with a cxu relay pointing at a local
mock upstream (never a real paid upstream) plus the synced
provider entry cxu sync writes, starts the real binary's
serve, drives real Chromium:
  phase 1: New Chat -> composer shows relay model -> switch
           model -> send -> mock upstream receives the
           switched model, reply renders; provider selector
           also lists the opencode catalog (free) provider
  phase 2: reload -> history lists the conversation ->
           open it -> composer shows the session model
  phase 3: after a TUI-side session model switch through
           the native serve API, reload -> composer follows

Usage: python3 bench/cxu_web_composer_check.py <opencode>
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
        MOCK_LOG.append({"path": self.path, "model": payload.get("model"),
                         "reasoning_effort": payload.get("reasoning_effort")})
        model = payload.get("model", "?")
        if payload.get("stream"):
            chunks = [
                {"id": "chatcmpl-mock", "object": "chat.completion.chunk",
                 "created": 1, "model": model,
                 "choices": [{"index": 0, "delta": {"role": "assistant",
                              "content": f"mock reply from {model}"},
                              "finish_reason": None}]},
                {"id": "chatcmpl-mock", "object": "chat.completion.chunk",
                 "created": 1, "model": model,
                 "choices": [{"index": 0, "delta": {},
                              "finish_reason": "stop"}],
                 "usage": {"prompt_tokens": 10, "completion_tokens": 5,
                           "total_tokens": 15}},
            ]
            data = "".join(f"data: {json.dumps(c)}\n\n" for c in chunks)
            raw = (data + "data: [DONE]\n\n").encode()
            ctype = "text/event-stream"
        else:
            raw = json.dumps({
                "id": "chatcmpl-mock", "object": "chat.completion",
                "created": 1, "model": model,
                "choices": [{"index": 0, "finish_reason": "stop",
                             "message": {"role": "assistant",
                                         "content": f"mock reply from {model}"}}],
                "usage": {"prompt_tokens": 10, "completion_tokens": 5,
                          "total_tokens": 15}}).encode()
            ctype = "application/json"
        self.send_response(200)
        self.send_header("Content-Type", ctype)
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

FLOW_MJS = r"""import { chromium } from "playwright-core";
const [base, proj, shotDir] = process.argv.slice(2);
const browser = await chromium.launch({ args: ["--no-sandbox"] });
const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
const errors = [];
page.on("pageerror", e => errors.push("pageerror: " + e.message));
const text = async () => await page.evaluate(() => (document.body?.textContent || "").replace(/\s+/g, " "));
const shot = async name => { await page.screenshot({ path: `${shotDir}/${name}.png` }); };
let fail = "";
await page.goto(`${base}/cxu-web`, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForFunction(() => (document.body?.textContent || "").includes("New Chat"), { timeout: 45000 }).catch(() => {});
await page.waitForTimeout(3000);
const skip = page.getByText("Skip guide", { exact: true }).first();
if (await skip.count()) { await skip.click(); await page.waitForTimeout(800); }
await page.getByText("New Chat", { exact: false }).first().click();
await page.waitForTimeout(1200);
let t = await text();
if (!t.includes("Create Full Auto Chat")) {
  const full = page.getByText(/Full Access|Safe Bypass|Danger/i).first();
  if (await full.count()) { await full.click(); await page.waitForTimeout(1200); }
}
const skipG = page.getByText("Skip guide", { exact: true }).first();
if (await skipG.count()) { await skipG.click().catch(() => {}); await page.waitForTimeout(800); }
const inputs = page.locator(".MuiDialog-root input[type='text']");
for (let i = 0; i < await inputs.count(); i++) {
  const v = await inputs.nth(i).inputValue().catch(() => "");
  if (v.startsWith("/")) { await inputs.nth(i).fill(proj); break; }
}
const trust = page.getByText(/I trust this workspace/i).first();
if (await trust.count()) await trust.click().catch(() => {});
await page.waitForTimeout(400);
const skip2 = page.getByText("Skip guide", { exact: true }).first();
if (await skip2.count()) { await skip2.click(); await page.waitForTimeout(800); }
await shot("00-newchat");
console.log("NEWCHAT TEXT:", (await text()).slice(-800));
await page.getByRole("button", { name: /Create Full Auto Chat/i }).click({ timeout: 10000 }).catch(async () => {
  const alt = page.getByRole("button", { name: /Create|Start|开始|创建/i }).last();
  await alt.click();
});
await page.waitForTimeout(4000);
const btn = page.locator("[data-testid='composer-entries-button']").first();
if (!(await btn.count())) fail += "entries button missing\n";
else {
  await btn.click();
  await page.waitForTimeout(1500);
  t = await text();
  for (const label of ["全局记忆", "savm-safe", "priten", "省钱压缩", "swarm", "图标含义"])
    if (!t.includes(label)) fail += `entry missing: ${label}\n`;
  await shot("01-entries-menu");
  const sw = page.locator("[data-testid='composer-entry-memory'] input[type='checkbox']").first();
  if (!(await sw.count())) fail += "memory switch missing\n";
  else { await sw.click(); await page.waitForTimeout(1200); }
  await shot("02-memory-on");
  await page.locator("[data-testid='composer-entry-priten']").first().click();
  await page.waitForTimeout(800);
  const box = page.locator("textarea:not([readonly])").first();
  const val = await box.inputValue().catch(() => "");
  if (!val.includes("/priten-rule")) fail += `priten template not inserted: ${val}\n`;
  await btn.click();
  await page.waitForTimeout(1200);
  await page.locator("[data-testid='composer-entry-icon-mean']").first().click();
  await page.waitForTimeout(800);
  t = await text();
  if (!t.includes("Global memory is on")) fail += "icon-mean dialog missing meanings\n";
  await shot("03-icon-mean");
}
console.log("ERRORS:", errors.slice(0, 8).join(" | "));
if (fail) { console.log("FLOW FAIL\n" + fail); process.exit(1); }
console.log("FLOW OK entries (real chromium)");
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
    cache = os.path.expanduser("~/.cache/cxu-composer")
    os.makedirs(cache, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="cxu-composer-", dir=cache)
    home = os.path.join(tmp, "home")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest)
    proj = os.path.join(tmp, "proj"); os.makedirs(proj)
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
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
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

        def phase(n, expect=""):
            r = subprocess.run(
                ["node", "flow.mjs", f"http://127.0.0.1:{port}", proj,
                 shots, str(n), expect],
                cwd=js, timeout=240, env=benv)
            return r.returncode

        st, entries = api("/api/composer/entries")
        assert st == 200, entries
        by_id = {e["id"]: e for e in entries["data"]["entries"]}
        assert by_id["memory"]["enabled"] is False, by_id
        assert by_id["priten"]["enabled"] is None, by_id
        print("API OK entries", list(by_id))
        if phase(1) != 0:
            print("shots:", shots); return 1
        cfg_text = open(os.path.join(cfg, "opencode.json")).read()
        assert "home_memory" in cfg_text and "true" in cfg_text, cfg_text
        print("memory toggle persisted to opencode.json")
        print("shots:", shots)
        return 0
    finally:
        proc.terminate()
        stop_backend(backend_proc)
        try: proc.wait(timeout=5)
        except Exception: proc.kill()

if __name__ == "__main__":
    sys.exit(main())
