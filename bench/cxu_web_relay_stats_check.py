#!/usr/bin/env python3
"""cxu-web real-browser flow (user 2026-12-31): Create Full
Auto Chat workspace write, Settings Relay channels from the
same cxu.json as the TUI, Gateway Stats from the same
cxu-requests.jsonl + price book.

Seeds an isolated HOME (relay + gateway log + manual price),
starts the real binary's serve, drives real Chromium:
plain /cxu-web (loopback, no token) -> New Chat -> Create
Full Auto Chat -> Settings -> Relay (seeded channel visible)
-> Gateway Stats (seeded numbers visible). Screenshots and
page text are printed; exit 0 only if every marker holds
and no workspace-file 404 toast appears.

Usage: python3 bench/cxu_web_relay_stats_check.py <opencode> [cxu-cli]
"""
import json, os, shutil, socket, subprocess, sys, tempfile, time
import urllib.request, urllib.error

FLOW_MJS = r"""
import { chromium } from "playwright-core";
const base = process.argv[2], proj = process.argv[3], shotDir = process.argv[4];
const browser = await chromium.launch({ args: ["--no-sandbox"] });
const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
const errors = [];
page.on("pageerror", e => errors.push("pageerror: " + e.message));
page.on("console", m => { if (m.type() === "error") errors.push("console: " + m.text().slice(0, 300)); });
const text = async () => await page.evaluate(() => {
  const root = document.body?.cloneNode(true);
  root?.querySelectorAll("script, style").forEach(e => e.remove());
  return (root?.textContent || "").replace(/\s+/g, " ");
});
const shot = async name => { await page.screenshot({ path: `${shotDir}/${name}.png` }); };
let fail = "";
const need = async (marker, label) => {
  const t = await text();
  if (!t.includes(marker)) { fail += `missing ${label}: ${marker}\n`; }
  return t;
};
await page.goto(`${base}/cxu-web`, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForFunction(() =>
  (document.body?.textContent || "").includes("New Chat"), { timeout: 45000 }).catch(() => {});
await page.waitForTimeout(2500);
await shot("01-main");
await need("New Chat", "main UI");
const skip = page.getByText("Skip guide", { exact: true }).first();
if (await skip.count()) { await skip.click(); await page.waitForTimeout(1000); }
// New Chat -> mode menu -> Full Access / Safe Bypass if present
await page.getByText("New Chat", { exact: false }).first().click();
await page.waitForTimeout(1200);
let t = await text();
if (!t.includes("Create Full Auto Chat")) {
  const full = page.getByText(/Full Access|Safe Bypass|Danger/i).first();
  if (await full.count()) { await full.click(); await page.waitForTimeout(1200); }
}
t = await need("Create Full Auto Chat", "danger dialog");
await shot("02-create-dialog");
// workspace path input: first text input holding a path
const inputs = page.locator(".MuiDialog-root input[type='text']");
const n = await inputs.count();
for (let i = 0; i < n; i++) {
  const v = await inputs.nth(i).inputValue().catch(() => "");
  if (v.startsWith("/")) {
    await inputs.nth(i).fill(proj);
    break;
  }
}
const trust = page.getByText(/I trust this workspace/i).first();
if (await trust.count()) await trust.click().catch(() => {});
await page.waitForTimeout(500);
await page.getByRole("button", { name: /Create Full Auto Chat/i }).click();
await page.waitForTimeout(3500);
t = await text();
if (t.includes("Failed to update workspace file")) fail += "workspace file 404 toast still present\n";
if (t.includes("Create Full Auto Chat") && t.includes("Choose workspace")) fail += "create dialog did not close\n";
await shot("03-after-create");
console.log("AFTER CREATE:", t.slice(0, 500));
// Settings
const settingsBox = await page.evaluate(() => {
  const els = [...document.querySelectorAll("button, [role='button'], a")];
  const visible = els.filter(e => {
    const r = e.getBoundingClientRect();
    return r.width > 0 && r.height > 0 && r.x >= 0 && r.y >= 0 && (e.textContent || "").includes("Settings");
  });
  const el = visible[visible.length - 1];
  if (!el) return null;
  const r = el.getBoundingClientRect();
  return { x: r.x + r.width / 2, y: r.y + r.height / 2, label: el.getAttribute("aria-label"), text: el.textContent };
});
console.log("SETTINGS BTN:", JSON.stringify(settingsBox));
if (!settingsBox) fail += "settings button not found\n";
else await page.mouse.click(settingsBox.x, settingsBox.y);
await page.waitForTimeout(2500);
t = await text();
console.log("SETTINGS:", t.slice(0, 800));
await shot("04-settings");
for (const gone of ["Assistant", "Appearance", "Layout", "Notifications", "Exit IP", "Pet Dock", "Members", "Connectors", "Security", "Privacy"]) {
  // nav labels only: relay page body may mention some words
  const nav = page.locator("[role='dialog'], .MuiDrawer-root").getByText(gone, { exact: true });
  if (await nav.count()) fail += `settings nav still shows ${gone}\n`;
}
// Relay tab
const relayTab = page.getByText(/^Relay( channels)?$/i).first();
if (await relayTab.count()) { await relayTab.click(); await page.waitForTimeout(2500); }
t = await text();
console.log("RELAY:", t.slice(0, 1000));
await shot("05-relay");
if (!t.includes("subq")) fail += "seeded relay subq not visible on Relay page\n";
if (t.includes("No relay channels found")) fail += "relay page still empty\n";
// Gateway Stats tab
const gwTab = page.getByText(/Gateway Stats/i).first();
if (await gwTab.count()) { await gwTab.click(); await page.waitForTimeout(3000); }
t = await text();
console.log("GATEWAY:", t.slice(0, 1200));
await shot("06-gateway");
const reqTab = page.getByText("Requests", { exact: true }).first();
if (await reqTab.count()) { await reqTab.click(); await page.waitForTimeout(3000); }
t = await text();
console.log("REQUESTS:", t.slice(0, 1600));
await shot("06b-requests");
if (!t.includes("$0.013350")) fail += "dated deepseek cost $0.013350 not visible in Requests\n";
if (t.includes("$0.000000")) fail += "fabricated $0.000000 still visible in Requests\n";
// About: ococ version from backend truth
const aboutTab = page.getByText("About", { exact: true }).first();
if (await aboutTab.count()) { await aboutTab.click(); await page.waitForTimeout(2000); }
t = await text();
console.log("ABOUT:", t.slice(0, 900));
await shot("07-about");
if (!t.includes("ococ version:")) fail += "about missing ococ version\n";
if (t.includes("Aligned upstream opencode:")) fail += "about still shows upstream version (UI own-version rule)\n";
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
    cxu_cli = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else None
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    asset = os.path.join(repo, "plugins/cxu/web/assets/index.html")
    cache = os.path.expanduser("~/.cache/cxu-flow")
    os.makedirs(cache, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="cxu-flow-", dir=cache)
    home = os.path.join(tmp, "home")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest)
    proj = os.path.join(tmp, "proj"); os.makedirs(proj)
    shutil.copy(asset, os.path.join(dest, "index.html"))
    if cxu_cli and os.path.exists(cxu_cli):
        shutil.copy(cxu_cli, os.path.join(cfg, "plugins/cxu/cxu"))
        os.chmod(os.path.join(cfg, "plugins/cxu/cxu"), 0o755)
    port = free_port()
    token = "flow-token-1234567890"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    # seeded relay: same cxu.json the TUI /cxu-replay edits
    with open(os.path.join(cfg, "cxu.json"), "w") as f:
        json.dump({"providers": [{
            "id": "subq", "name": "subq", "kind": "responsesRelay",
            "baseUrl": "https://example.invalid/v1",
            "defaultModel": "subq-savant-1.4",
            "nativeModels": ["subq-savant-1.4"], "modelAliases": [],
            "groups": [{"id": "default", "name": "default", "kind": "text",
                        "status": "enabled", "groupRatio": 1,
                        "keys": ["sk-seeded-1234567890"],
                        "models": ["subq-savant-1.4"],
                        "responseProtocol": "openai"}],
            "createdAt": 1, "updatedAt": 1}]}, f)
    with open(os.path.join(cfg, "token-prices.json"), "w") as f:
        json.dump({"models": {
            "subq/default/subq-savant-1.4": {
                "currency": "USD", "source": "manual", "input": 10,
                "output": 20, "cacheRead": 1, "cacheWrite": 2},
            # undated manual price must price the dated
            # gateway model (user 2026-12-31: cost $0.000000)
            "deepseek/deepseek-v4.1-flash": {
                "currency": "USD", "source": "manual", "input": 1,
                "output": 2, "cacheRead": 0.1, "cacheWrite": 1}}}, f)
    now_ms = int(time.time() * 1000)
    with open(os.path.join(cfg, "cxu-requests.jsonl"), "w") as f:
        for status, inp, cached, out in [(200, 1100, 1000, 50), (500, 100, 0, 0)]:
            f.write(json.dumps({
                "at": now_ms, "provider": "subq", "group": "default",
                "model": "subq-savant-1.4", "key": "sk-...",
                "status": status, "ms": 100, "inputTokens": inp,
                "cachedInputTokens": cached, "cacheWriteInputTokens": 0,
                "outputTokens": out, "costUsd": 9.99}) + "\n")
        # dated model, no recorded costUsd (gateway had no
        # rate): price book must price it 0.01335
        f.write(json.dumps({
            "at": now_ms, "provider": "adaptionlabs", "group": "default",
            "model": "deepseek-v4.1-flash-1017", "key": "sk-...",
            "status": 200, "ms": 60000, "inputTokens": 100000,
            "cachedInputTokens": 98500, "cacheWriteInputTokens": 0,
            "outputTokens": 1000}) + "\n")
        # unknown model, no price anywhere: costUsd omitted,
        # never a fabricated $0.000000
        f.write(json.dumps({
            "at": now_ms, "provider": "adaptionlabs", "group": "default",
            "model": "mystery-model-9", "key": "sk-...",
            "status": 200, "ms": 100, "inputTokens": 500,
            "cachedInputTokens": 0, "cacheWriteInputTokens": 0,
            "outputTokens": 10}) + "\n")
    env = dict(os.environ, HOME=home, OPENCODE_SERVER_PASSWORD="flow-pass",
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
        # API-level assertions first (same store / same stats)
        def api(path):
            req = urllib.request.Request(
                f"http://127.0.0.1:{port}{path}",
                headers={"x-codex-ui-token": token})
            with urllib.request.urlopen(req, timeout=5) as r:
                return json.load(r)
        relay = api("/api/codex/relay-settings")
        assert relay["data"] and relay["data"][0]["providerId"] == "subq", relay
        assert "sk-seeded" not in json.dumps(relay), "key leaked in relay list"
        summary = api("/api/gateway/tokens/summary")["data"]["all"]
        assert summary["input"] == 101700 and summary["cachedRead"] == 99500, summary
        # 0.004 subq (price book over recorded 9.99) + 0.01335
        # dated deepseek via undated manual price; mystery
        # model unpriced, contributes no fake zero
        assert abs(summary["cost"] - 0.01735) < 1e-9, summary
        assert summary["unpricedCount"] == 1, summary
        reqs = api("/api/gateway/requests?limit=10")["data"]["entries"]
        by_model = {r["model"]: r for r in reqs}
        ds = by_model["deepseek-v4.1-flash-1017"]
        assert abs(ds["costUsd"] - 0.01335) < 1e-9, ds
        assert ds["cacheHitRate"] == 98.5, ds
        assert "costUsd" not in by_model["mystery-model-9"], by_model
        about = api("/api/about")["data"]
        assert about["internalVersion"].startswith("0.1."), about
        assert about["upstreamVersion"] == "2.6.6", about
        print("API OK relay+gateway", summary, about)
        js = os.path.join(tmp, "js"); os.makedirs(js)
        with open(os.path.join(js, "flow.mjs"), "w") as f: f.write(FLOW_MJS)
        subprocess.run(["npm", "init", "-y"], cwd=js, check=True,
                       stdout=subprocess.DEVNULL)
        subprocess.run(["npm", "i", "playwright-core", "--no-audit", "--no-fund"],
                       cwd=js, check=True, stdout=subprocess.DEVNULL)
        benv = dict(os.environ, PLAYWRIGHT_BROWSERS_PATH=os.path.join(tmp, "browsers"))
        subprocess.run(["npx", "playwright-core", "install", "chromium-headless-shell"],
                       cwd=js, check=True, env=benv, stdout=subprocess.DEVNULL)
        shots = os.path.join(tmp, "shots"); os.makedirs(shots)
        r = subprocess.run(["node", "flow.mjs", f"http://127.0.0.1:{port}", proj, shots],
                           cwd=js, timeout=240, env=benv)
        print("shots:", shots)
        ws_file = os.path.join(proj, "cxu.code-workspace")
        agents = os.path.join(proj, "AGENTS.md")
        print("workspace file:", os.path.exists(ws_file),
              open(ws_file).read() if os.path.exists(ws_file) else "")
        print("AGENTS.md:", os.path.exists(agents))
        if r.returncode == 0 and not (os.path.exists(ws_file) and os.path.exists(agents)):
            print("FLOW FAIL workspace artifacts missing")
            return 1
        return r.returncode
    finally:
        proc.terminate()
        stop_backend(backend_proc)
        try: proc.wait(timeout=5)
        except Exception: proc.kill()

if __name__ == "__main__":
    sys.exit(main())
