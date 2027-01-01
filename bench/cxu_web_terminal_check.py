#!/usr/bin/env python3
"""cxu-web terminal display (user 2027-01-01): thread/tui/start
was unsupported; OpenCode tab must render the ococ TUI in
xterm over a server PTY. Mock upstream (127.0.0.1 only);
real Chromium: web turn, switch CLI to OpenCode, type in
terminal, resize, switch back to WEB, close page, PTY
child reaped after grace (no orphan --session process).
Usage: python3 bench/cxu_web_terminal_check.py <opencode>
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
        if not has_tool_result and "make todo" in last_user:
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
const [base, proj, shotDir, phase] = process.argv.slice(2);
const browser = await chromium.launch({ args: ["--no-sandbox"] });
const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
const errors = [];
page.on("pageerror", e => errors.push("pageerror: " + e.message));
page.on("response", r => { if (r.status() >= 400) errors.push(`HTTP ${r.status()} ${r.url().slice(0, 140)}`); });
const text = async () => await page.evaluate(() => {
  const root = document.body?.cloneNode(true);
  root?.querySelectorAll("script, style").forEach(e => e.remove());
  return (root?.textContent || "").replace(/\s+/g, " ");
});
const shot = async name => { await page.screenshot({ path: `${shotDir}/${name}.png`, fullPage: true }); };
let fail = "";
await page.goto(`${base}/cxu-web`, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForFunction(() =>
  (document.body?.textContent || "").includes("New Chat"), { timeout: 45000 }).catch(() => {});
await page.waitForTimeout(3000);
const skip = page.getByText("Skip guide", { exact: true }).first();
if (await skip.count()) { await skip.click({ force: true }).catch(() => {}); await page.waitForTimeout(800); }

// create a chat (same path as the waterfall bench); wait
// until the seeded relay is visible or New Chat lands on
// the beginner no-relay path under load
for (let i = 0; i < 4; i++) {
  const ready = await page.waitForFunction(() =>
    !(document.body?.textContent || "").includes("No relay is configured yet"),
    { timeout: 20000 }).then(() => true).catch(() => false);
  if (ready) break;
  await page.reload({ waitUntil: "domcontentloaded" }).catch(() => {});
  await page.waitForTimeout(4000);
}
await page.getByText("New Chat", { exact: false }).first().click({ force: true });
await page.waitForTimeout(4000);
await shot("00-newchat");
console.log("AFTER NEWCHAT:", (await text()).slice(0, 500));
// setup guide can appear late and block the workspace chooser
for (let i = 0; i < 3; i++) {
  const skip2 = page.getByText("Skip guide", { exact: true }).first();
  if (await skip2.count()) { await skip2.click({ force: true }).catch(() => {}); await page.waitForTimeout(1000); }
  else break;
}
// inline workspace chooser: fill proj, Use workspace
{
  const wsInputs = page.locator("input[type='text']");
  for (let i = 0; i < await wsInputs.count(); i++) {
    const v = await wsInputs.nth(i).inputValue().catch(() => "");
    if (v.startsWith("/")) { await wsInputs.nth(i).fill(proj); break; }
  }
  const useWs = page.getByRole('button', { name: /Use workspace/i }).first();
  if (await useWs.count()) { await useWs.click({ force: true }).catch(() => {}); await page.waitForTimeout(3000); }
  await shot("00b-workspace");
  console.log("AFTER WORKSPACE:", (await text()).slice(0, 500));
}
let t = await text();
for (let attempt = 0; attempt < 6 && !t.includes("Create Full Auto Chat"); attempt++) {
  const full = page.getByText(/Full Access|Safe Bypass|Danger/i).first();
  if (await full.count()) { await full.click().catch(() => {}); }
  await page.waitForTimeout(2000);
  t = await text();
}
const hasCreate = t.includes("Create Full Auto Chat");
if (!hasCreate) console.log("no create dialog; composer direct");
const inputs = page.locator(".MuiDialog-root input[type='text']");
for (let i = 0; i < await inputs.count(); i++) {
  const v = await inputs.nth(i).inputValue().catch(() => "");
  if (v.startsWith("/")) { await inputs.nth(i).fill(proj); break; }
}
const trust = page.getByText(/I trust this workspace/i).first();
if (await trust.count()) await trust.click().catch(() => {});
await page.waitForTimeout(400);
if (hasCreate) {
  await page.getByRole('button', { name: /Create Full Auto Chat/i }).click({ force: true });
  await page.waitForTimeout(4000);
}
await page.locator("[aria-label='Model']").first().click().catch(() => {});
await page.waitForTimeout(1000);
const opt = page.getByText("subq-savant-1.5", { exact: false }).last();
if (await opt.count()) { await opt.click().catch(() => {}); await page.waitForTimeout(800); }
const maxBtn = page.getByText("Max", { exact: true }).last();
if (await maxBtn.count()) {
  await maxBtn.click({ force: true }).catch(() => {});
  await page.waitForTimeout(800);
  const high = page.getByText("High", { exact: true }).last();
  if (await high.count()) { await high.click({ force: true }).catch(() => {}); await page.waitForTimeout(800); }
  else await page.keyboard.press("Escape");
}
// one web turn so the session has history
await page.waitForFunction(() =>
  document.querySelector("textarea:not([readonly])") &&
  document.querySelector("button[aria-label='Send']"),
  { timeout: 45000 }).catch(() => {});
const box = page.locator("textarea:not([readonly])").first();
await box.click();
await box.fill("hi terminal");
await page.waitForTimeout(400);
await page.locator("button[aria-label='Send']").first().click({ force: true });
await page.waitForTimeout(4000);
if ((await box.inputValue().catch(() => "")) === "hi terminal"
    && !(await text()).includes("Running")) {
  await page.locator("button[aria-label='Send']").first().click({ force: true });
}
await page.waitForFunction(() =>
  (document.body?.textContent || "").includes("reply to hi terminal"),
  { timeout: 150000 }).catch(() => { fail += "web reply not rendered\n"; });
await page.waitForTimeout(2000);
await shot("01-web");

// switch CLI backend to OpenCode -> native TUI in xterm
await page.locator("[data-testid='topbar-cli-switcher-trigger']").first().click({ force: true });
await page.waitForTimeout(1500);
await shot("02-cli-switcher");
// WEB mode for external CLIs must be on or Switch to WEB
// is gated back to TUI (original frontend rule)
const webMode = page.locator("[data-testid='cli-web-mode-switch'] input").first();
if (await webMode.count()) {
  const checked = await webMode.isChecked().catch(() => false);
  if (!checked) { await webMode.click({ force: true }).catch(() => {}); await page.waitForTimeout(800); }
}
const tile = page.locator("[data-testid='cli-version-tile-opencode']").first();
if (!(await tile.count())) fail += "opencode cli tile missing\n";
await tile.click({ force: true, position: { x: 10, y: 12 } }).catch(e => { fail += "tile click: " + e.message + "\n"; });
await page.waitForFunction(() =>
  document.querySelector("[data-testid='thread-tui-view']"),
  { timeout: 30000 }).catch(() => { fail += "thread-tui-view never mounted\n"; });
// xterm rows carry the ococ TUI frame; wait for session history text
await page.waitForFunction(() => {
  const view = document.querySelector("[data-testid='thread-tui-view']");
  const txt = view?.textContent || "";
  return txt.includes("hi terminal") || txt.includes("reply to hi terminal");
}, { timeout: 120000 }).catch(() => { fail += "TUI frame did not show session history\n"; });
await page.waitForTimeout(2000);
await shot("03-tui");
t = await text();
if (t.includes("unsupported cxu rpc")) fail += "unsupported rpc still shown\n";
console.log("TUI TAIL:", t.slice(-700));

// type a message inside the terminal
const termBox = page.locator("[data-testid='thread-tui-view'] textarea").first();
await termBox.click({ force: true }).catch(() => {});
await page.keyboard.type("hi from tui", { delay: 30 });
await page.waitForTimeout(600);
await shot("04-tui-typed");
await page.keyboard.press("Enter");
await page.waitForFunction(() => {
  const view = document.querySelector("[data-testid='thread-tui-view']");
  return (view?.textContent || "").includes("reply to hi from tui");
}, { timeout: 150000 }).catch(() => { fail += "TUI turn reply not rendered in terminal\n"; });
await page.waitForTimeout(1500);
await shot("05-tui-reply");

// resize: viewport change must not blank/corrupt the frame
await page.setViewportSize({ width: 1000, height: 760 });
await page.waitForTimeout(2500);
await shot("06-tui-resized");
const afterResize = await page.evaluate(() =>
  document.querySelector("[data-testid='thread-tui-view']")?.textContent || "");
if (!afterResize.includes("hi from tui")) fail += "terminal blank after resize\n";

// switch back to WEB: waterfall must show both turns
await page.mouse.move(940, 90);
await page.waitForTimeout(600);
const switchBtn = page.getByRole('button', { name: /Switch to WEB/i }).first();
if (!(await switchBtn.count())) fail += "Switch to WEB button missing\n";
await switchBtn.evaluate(el => el.click()).catch(e => { fail += "switch click: " + e.message + "\n"; });
{
  let okWeb = false;
  for (let i = 0; i < 30 && !okWeb; i++) {
    await page.evaluate(() => {
      document.querySelectorAll("*").forEach(el => {
        if (el.scrollHeight > el.clientHeight + 40) el.scrollTop = el.scrollHeight;
      });
    }).catch(() => {});
    await page.waitForTimeout(2000);
    const txt = await text();
    okWeb = txt.includes("hi from tui") && txt.includes("reply to hi from tui")
      && !(await page.locator("[data-testid='thread-tui-view']").count());
  }
  if (!okWeb) fail += "web waterfall missing TUI turn after switch\n";
}
await page.waitForTimeout(2000);
await shot("07-web-again");
console.log("WEB TAIL:", (await text()).slice(-700));
console.log("ERRORS:", errors.slice(0, 8).join(" | "));
if (fail) { console.log("FLOW FAIL\n" + fail); process.exit(1); }
console.log("FLOW OK terminal (real chromium)");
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
    cache = os.path.expanduser("~/.cache/cxu-terminal")
    os.makedirs(cache, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="cxu-terminal-", dir=cache)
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
                   "permission": {"subagent": "allow", "task": "allow",
                                  "todowrite": "allow", "shell": "allow"},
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
               OPENCODE_FLAGS="todo",
               OCOC_CXUWEB_TERM_GRACE_S="2")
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
                cwd=js, timeout=900, env=benv)
            return r.returncode

        if phase(1) != 0 and phase(1) != 0:
            print("shots:", shots); return 1
        print("mock requests:", MOCK_LOG)
        deadline = time.time() + 25
        orphans = ["pending"]
        while time.time() < deadline and orphans:
            orphans = []
            for pid in os.listdir("/proc"):
                if not pid.isdigit() or int(pid) == os.getpid():
                    continue
                try:
                    with open(f"/proc/{pid}/cmdline", "rb") as f:
                        cmd = f.read().replace(b"\0", b" ").decode(
                            "utf-8", "replace")
                except Exception:
                    continue
                if binary in cmd and "--session" in cmd:
                    orphans.append((pid, cmd[:160]))
            if orphans:
                time.sleep(1)
        if orphans:
            print("ORPHAN PTY CHILDREN:", orphans)
            print("shots:", shots); return 1
        print("shots:", shots)
        print("TERMINAL OK")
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
