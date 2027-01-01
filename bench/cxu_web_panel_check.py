#!/usr/bin/env python3
"""cxu-web right-panel + Command Center real-browser check
(user 2027-01-01: right panel git/terminal/etc all do;
Command Center is the focus).

Real serve + real Chromium. Mock upstream is a local
127.0.0.1 chat/completions server that answers the setting
assistant with structured actions (create_thread), so the
assistant loop, dispatch registry and board are exercised
end to end without a real provider. Git/Explorer/Terminal
transcript/group/settings go through the same HTTP/WS
surfaces the copied front-end uses; tabs are clicked and
screenshotted.

Usage: python3 bench/cxu_web_panel_check.py <opencode>
"""
import json, os, shutil, socket, subprocess, sys, tempfile, threading, time
import urllib.request, urllib.error
from http.server import BaseHTTPRequestHandler, HTTPServer

PANEL_MJS = r"""
import { chromium } from "playwright-core";
const base = process.argv[2], token = process.argv[3], proj = process.argv[4], shots = process.argv[5];
const browser = await chromium.launch({ args: ["--no-sandbox"] });
const page = await browser.newPage({ viewport: { width: 1600, height: 1000 } });
const errors = [];
page.on("pageerror", e => errors.push("pageerror: " + e.message));
await page.goto(`${base}/cxu-web?token=${token}`, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForTimeout(6000);
const api = async (method, path, body) => page.evaluate(async ([method, path, body, token]) => {
  const r = await fetch(path, { method, headers: { "content-type": "application/json", "x-codex-ui-token": token },
    body: body === null ? undefined : JSON.stringify(body) });
  const text = await r.text();
  let json = null; try { json = JSON.parse(text); } catch {}
  return { status: r.status, json, text: text.slice(0, 2000) };
}, [method, path, body, token]);
const results = {};
// Git: status -> stage-all -> commit -> history
results.gitStatus = await api("POST", "/api/workspace/git", { method: "ui/git/status", params: { cwd: proj } });
results.gitStage = await api("POST", "/api/workspace/git", { method: "ui/git/stage-all", params: { cwd: proj } });
results.gitCommit = await api("POST", "/api/workspace/git", { method: "ui/git/commit", params: { cwd: proj, message: "panel init" } });
results.gitHistory = await api("POST", "/api/workspace/git", { method: "ui/git/history", params: { cwd: proj, limit: 5 } });
// Explorer read/write
results.read = await api("POST", "/api/workspace/read-file", { path: proj + "/a.txt" });
results.write = await api("POST", "/api/workspace/write-file",
  { path: proj + "/a.txt", dataBase64: Buffer.from("edited by panel\n").toString("base64") });
results.create = await api("POST", "/api/workspace/create-file", { path: proj + "/b.md" });
// Command Center: board, group, toggle, assistant dispatch
results.board = await api("POST", "/api/codex/orchestration/board",
  { authorBackend: "check", kind: "note", title: "panel", body: "board works" });
results.orch = await api("GET", "/api/codex/orchestration/status", null);
results.toggle = await api("PATCH", "/api/codex/settings/codex-cli", { enabled: true });
results.toggleRead = await api("GET", "/api/codex/settings/codex-cli", null);
results.assistant = await api("POST", "/api/codex/setting-assistant/chat",
  { messages: [{ role: "user", content: "派一个任务：说 hi" }] });
results.orchAfter = await api("GET", "/api/codex/orchestration/status", null);
// tabs + screenshots
for (const [name, label] of [["command-center", "Command Center"], ["explorer", "Explorer"], ["git", "Git"], ["terminal", "Terminal"], ["preview", "Preview"]]) {
  const tab = page.getByRole("tab", { name: new RegExp(label) }).first();
  if (await tab.count()) { await tab.click().catch(() => {}); await page.waitForTimeout(2500); }
  await page.screenshot({ path: `${shots}/${name}.png` });
}
console.log(JSON.stringify(results).slice(0, 6000));
const text = await page.evaluate(() => document.getElementById("root")?.textContent || "");
const ok =
  results.gitStatus.json?.data?.isRepository === true &&
  JSON.stringify(results.gitHistory.json).includes("panel init") &&
  atob(results.read.json?.data?.dataBase64 || "") === "hello panel\n" &&
  results.write.status === 200 && results.create.status === 200 &&
  JSON.stringify(results.orch.json).includes("board works") &&
  results.toggleRead.json?.data?.settings?.enabled === true &&
  JSON.stringify(results.assistant.json).includes("create_thread") &&
  JSON.stringify(results.orchAfter.json).includes("dispatch") &&
  !/UI-RENDER|could not start/.test(text);
console.log(ok ? "PANEL OK (real chromium)" : "PANEL FAIL");
if (!ok) console.log("ERRORS:", errors.slice(0, 5).join("\n"));
await browser.close();
process.exit(ok ? 0 : 1);
"""

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cxu_web_harness import spawn_backend, stop_backend

def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]; s.close(); return port

class MockUpstream(BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_POST(self):
        length = int(self.headers.get("content-length") or 0)
        self.rfile.read(length)
        reply = json.dumps({
            "reply": "已派发一个任务到 ococ 对话。",
            "actions": [{"action": "create_thread", "cliBackend": "mini",
                         "providerId": "mockrelay", "groupId": "g1",
                         "model": "mock-model", "prompt": "say hi"}]})
        body = json.dumps({"choices": [{"message": {"role": "assistant",
                                                     "content": reply}}]}).encode()
        self.send_response(200)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers(); self.wfile.write(body)

def main():
    binary = os.path.abspath(sys.argv[1])
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    asset = os.path.join(repo, "plugins/cxu/web/assets/index.html")
    tmp = tempfile.mkdtemp(prefix="cxu-panel-")
    home = os.path.join(tmp, "home"); proj = os.path.join(tmp, "proj")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest); os.makedirs(proj)
    shutil.copy(asset, os.path.join(dest, "index.html"))
    subprocess.run(["git", "init", "-q"], cwd=proj, check=True)
    subprocess.run(["git", "config", "user.email", "t@t"], cwd=proj, check=True)
    subprocess.run(["git", "config", "user.name", "t"], cwd=proj, check=True)
    with open(os.path.join(proj, "a.txt"), "w") as f: f.write("hello panel\n")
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
    port = free_port(); token = "panel-check-token-123456"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    env = dict(os.environ, HOME=home, OPENCODE_SERVER_PASSWORD="panel-check",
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
        js = os.environ.get("CXU_PANEL_JS_DIR") or os.path.join(tmp, "js")
        os.makedirs(js, exist_ok=True)
        with open(os.path.join(js, "panel.mjs"), "w") as f: f.write(PANEL_MJS)
        browsers = os.path.join(js, "browsers")
        if not os.path.isdir(os.path.join(js, "node_modules", "playwright-core")):
            subprocess.run(["npm", "init", "-y"], cwd=js, check=True,
                           stdout=subprocess.DEVNULL)
            subprocess.run(["npm", "i", "playwright-core", "--no-audit", "--no-fund"],
                           cwd=js, check=True, stdout=subprocess.DEVNULL)
        benv = dict(os.environ, PLAYWRIGHT_BROWSERS_PATH=browsers)
        import glob as _glob
        if not _glob.glob(os.path.join(browsers, "*", "*", "chrome-headless-shell")):
            subprocess.run(["npx", "playwright-core", "install", "chromium-headless-shell"],
                           cwd=js, check=True, env=benv, stdout=subprocess.DEVNULL)
        shots = os.path.expanduser("~/workspace/cxuweb-panel-shots")
        os.makedirs(shots, exist_ok=True)
        r = subprocess.run(["node", "panel.mjs", f"http://127.0.0.1:{port}",
                            token, proj, shots],
                           cwd=js, timeout=240, env=benv)
        with open(os.path.join(proj, "a.txt")) as f:
            print("a.txt after:", repr(f.read()))
        return r.returncode
    finally:
        proc.terminate()
        stop_backend(backend_proc)
        try: proc.wait(timeout=5)
        except Exception: proc.kill()
        mock.shutdown()

if __name__ == "__main__":
    sys.exit(main())
