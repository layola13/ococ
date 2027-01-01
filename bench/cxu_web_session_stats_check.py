#!/usr/bin/env python3
"""cxu-web Session Status real data (user 2027-01-01):
turn/thread/project cards + input/output/reasoning/cache
detail rows from the same records/price book as the TUI
sidebar. Mock upstream usage carries cache + reasoning;
price book seeded for the relay model. Real Chromium sends
two turns, opens Session Status, asserts no waiting cards,
detail rows and nonzero cost.
Usage: python3 bench/cxu_web_session_stats_check.py <opencode>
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
                c["usage"] = {"prompt_tokens": 1120,
                              "completion_tokens": 60,
                              "total_tokens": 1180,
                              "prompt_tokens_details":
                                  {"cached_tokens": 1000},
                              "completion_tokens_details":
                                  {"reasoning_tokens": 10}}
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
const markers = ["hi waterfall", "reply to hi waterfall",
  "who are you waterfall", "reply to who are you waterfall",
  "make todo please", "waterfall step two", "todo list updated reply",
  "spawn child please", "subagent finished reply"];
const checkOrder = async label => {
  // virtual list DOM order is not visual order; compare
  // rendered Y positions of each marker's row element
  const ys = await page.evaluate((markers) => {
    const els = [...document.querySelectorAll("div, span, p")];
    return markers.map(m => {
      let best = null;
      for (const el of els) {
        if ((el.textContent || "").includes(m)) {
          const r = el.getBoundingClientRect();
          if (r.height > 0 && r.height < 400 &&
              (!best || r.height < best.height))
            best = { top: r.top + window.scrollY, height: r.height };
        }
      }
      return best ? Math.round(best.top) : null;
    });
  }, markers);
  console.log(label, "ys:", ys.join(","));
  for (let i = 0; i < markers.length; i++) {
    if (ys[i] === null) fail += `${label}: missing marker ${markers[i]}\n`;
    else if (i > 0 && ys[i - 1] !== null && ys[i] < ys[i - 1])
      fail += `${label}: out of order at ${markers[i]}\n`;
  }
  const t = await text();
  if (/waiting/i.test(t)) fail += `${label}: waiting row still visible\n`;
};
const skipGuide = async () => {
  for (let i = 0; i < 8; i++) {
    if (!(await text()).includes("Setup guide")) return;
    await page.evaluate(() => {
      const btn = [...document.querySelectorAll("button")].find(b => (b.textContent || "").trim() === "Skip guide");
      if (btn) btn.click();
    }).catch(() => {});
    await page.waitForTimeout(1200);
  }
};
await page.goto(`${base}/cxu-web`, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForFunction(() =>
  (document.body?.textContent || "").includes("New Chat"), { timeout: 45000 }).catch(() => {});
await page.waitForTimeout(3000);
console.log("BOOT tail:", (await text()).slice(-600));
await shot("00-boot").catch(e => console.log("shot err", e.message));
await skipGuide();
const send = async (msg, expect) => {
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

if (phase === "1") {
  await page.getByText("New Chat", { exact: false }).first().click({ force: true });
  await page.waitForTimeout(2000);
  let t = await text();
  for (let attempt = 0; attempt < 3 && !t.includes("Create Full Auto Chat"); attempt++) {
    const full = page.getByText(/Full Access|Safe Bypass|Danger/i).first();
    if (await full.count()) { await full.click().catch(() => {}); }
    await page.waitForTimeout(2000);
    t = await text();
  }
  console.log("BEFORE CREATE tail:", t.slice(-500)); await shot("00-create-dialog").catch(e => console.log("shot err", e.message));
  if (!t.includes("Create Full Auto Chat")) {
    console.log("CREATE DIALOG MISSING, page tail:", t.slice(-800));
    fail += "create dialog missing\n";
  }
  const inputs = page.locator(".MuiDialog-root input[type='text']");
  for (let i = 0; i < await inputs.count(); i++) {
    const v = await inputs.nth(i).inputValue().catch(() => "");
    if (v.startsWith("/")) { await inputs.nth(i).fill(proj); break; }
  }
  await skipGuide();
  const trust = page.getByText(/I trust this workspace/i).first();
  if (await trust.count()) await trust.click({ force: true }).catch(() => {});
  await page.waitForTimeout(400);
  await skipGuide();
  await page.getByRole('button', { name: /Create Full Auto Chat/i }).click({ force: true });
  await page.waitForTimeout(4000);
  // default effort Max has no variant on the seeded relay
  // model (provider.no-route); switch model + effort like
  // the composer bench does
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
  await shot("00-composer");
  await send("hi stats", "reply to hi stats");
  await send("again stats", "reply to again stats");
  await page.waitForTimeout(1500);
  const statsBtn = page.locator("button[aria-label='Open session stats']").first();
  if (await statsBtn.count()) { await statsBtn.click({ force: true }); }
  else fail += "session stats button missing\n";
  await page.waitForTimeout(2500);
  await shot("01-session-status");
  t = await text();
  console.log("STATS TAIL:", t.slice(-1400));
  if (!t.includes("Session Status")) fail += "session status panel missing\n";
  if (t.includes("waiting for usage")) fail += "waiting for usage still visible\n";
  for (const marker of ["Thread tokens", "Project tokens", "Turn detail", "Thread detail", "Project detail", "Cache rate", "Cache read 2,000", "Reasoning 20"]) {
    if (!t.includes(marker)) fail += `stats marker missing: ${marker}\n`;
  }
  if (!/Thread cost \$0\.00[1-9]/.test(t) && !/Cost \$0\.00[1-9]/.test(t))
    fail += "thread cost not priced\n";
  await page.goto(`${base}/cxu-web`, { waitUntil: "domcontentloaded", timeout: 60000 });
  await page.waitForTimeout(5000);
  await skipGuide();
  const conv = page.getByText(/reply to Here is/).first();
  if (await conv.count()) { await conv.click({ force: true }).catch(() => {}); await page.waitForTimeout(3000); }
  const statsBtn2 = page.locator("button[aria-label='Open session stats']").first();
  if (await statsBtn2.count()) { await statsBtn2.click({ force: true }); }
  await page.waitForTimeout(2500);
  await shot("02-session-status-reload");
  const t2 = await text();
  console.log("STATS RELOAD TAIL:", t2.slice(-900));
  if (t2.includes("waiting for usage")) fail += "reload waiting for usage\n";
  if (!t2.includes("Thread detail")) fail += "reload detail missing\n";
} else {
  await page.goto(`${base}/cxu-web`, { waitUntil: "domcontentloaded", timeout: 60000 });
  await page.waitForTimeout(5000);
  for (let i = 0; i < 6; i++) {
    const skip = page.getByRole("button", { name: /Skip guide/i }).first();
    if (!(await skip.count())) break;
    await skip.click({ force: true }).catch(() => {});
    await page.waitForTimeout(1000);
    if (!(await text()).includes("Setup guide")) break;
  }
  const conv = page.getByText(/reply to Here is/).first();
  if (await conv.count()) { await conv.click({ force: true }).catch(() => {}); await page.waitForTimeout(3000); }
  const statsBtn2 = page.locator("button[aria-label='Open session stats']").first();
  if (await statsBtn2.count()) { await statsBtn2.click({ force: true }); }
  await page.waitForTimeout(2500);
  await shot("02-session-status-reload");
  const t2 = await text();
  console.log("STATS RELOAD TAIL:", t2.slice(-1000));
  if (t2.includes("waiting for usage")) fail += "reload waiting for usage\n";
  if (!t2.includes("Thread detail")) fail += "reload detail missing\n";
}
console.log("ERRORS:", errors.slice(0, 8).join(" | "));
if (fail) { console.log("FLOW FAIL\n" + fail); process.exit(1); }
console.log(`FLOW OK phase ${phase} (real chromium)`);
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
    cache = os.path.expanduser("~/.cache/cxu-session-stats")
    os.makedirs(cache, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="cxu-session-stats-", dir=cache)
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
    with open(os.path.join(cfg, "token-prices.json"), "w") as f:
        json.dump({"models": {"subq/subq-savant-1.5": {
            "currency": "USD", "source": "manual", "input": 10,
            "output": 20, "cacheRead": 1, "cacheWrite": 2}}}, f)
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
                cwd=js, timeout=420, env=benv)
            return r.returncode

        if phase(1) != 0:
            print("shots:", shots); return 1
        print("mock requests:", MOCK_LOG)
        print("shots:", shots)
        print("SESSION STATS OK")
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
