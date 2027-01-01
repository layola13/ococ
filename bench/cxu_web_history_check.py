#!/usr/bin/env python3
"""cxu-web Conversations history (user 2026-12-31): the
OpenCode tab read "No sessions for this CLI" right after
chatting, and the CLI tab row showed every CLI whether
installed or not.

Seeds an isolated HOME with exactly two fake external CLIs
on PATH (codex, claude), creates two sessions through the
native serve API (the TUI store), starts serve, drives
real Chromium:
  - history panel lists both sessions on the default tab
  - switching to the OpenCode tab still lists them
    (thread/list labels ococ sessions with the scoped tab)
  - search filters, clicking a session opens it
  - the tab row shows only mini/freehand/opencode + the
    two installed CLIs, no uninstalled icons

Usage: python3 bench/cxu_web_history_check.py <opencode>
"""
import base64, json, os, shutil, socket, subprocess, sys, tempfile, time
import urllib.request, urllib.error

FLOW_MJS = r"""
import { chromium } from "playwright-core";
const [base, shotDir] = process.argv.slice(2);
const browser = await chromium.launch({ args: ["--no-sandbox"] });
const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
const errors = [];
page.on("pageerror", e => errors.push("pageerror: " + e.message));
const text = async () => await page.evaluate(() => {
  const root = document.body?.cloneNode(true);
  root?.querySelectorAll("script, style").forEach(e => e.remove());
  return (root?.textContent || "").replace(/\s+/g, " ");
});
const shot = async name => { await page.screenshot({ path: `${shotDir}/${name}.png` }); };
let fail = "";
await page.goto(`${base}/cxu-web`, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForFunction(() =>
  (document.body?.textContent || "").includes("New Chat"), { timeout: 45000 }).catch(() => {});
await page.waitForTimeout(3000);
const skip = page.getByText("Skip guide", { exact: true }).first();
if (await skip.count()) { await skip.click(); await page.waitForTimeout(800); }
const showHistory = page.locator("button[aria-label='Show history panel']").first();
if (await showHistory.count()) { await showHistory.click().catch(() => {}); }
await page.waitForFunction(() =>
  (document.body?.textContent || "").includes("Conversations"), { timeout: 30000 }).catch(() => {});
await page.waitForFunction(() =>
  (document.body?.textContent || "").includes("history alpha seeded"), { timeout: 30000 })
  .catch(() => { fail += "default tab does not list seeded session\n"; });
await page.waitForTimeout(1500);
let t = await text();
if (!t.includes("history beta seeded")) fail += "second seeded session missing\n";
await shot("01-history-default");
// tab row: only installed CLIs + embedded backends
const tabs = await page.evaluate(() => {
  const sidebar = [...document.querySelectorAll("[data-testid='history-sidebar']")]
    .find(el => el.offsetParent !== null);
  if (!sidebar) return [];
  return [...sidebar.querySelectorAll("button[aria-pressed]")]
    .map(b => b.getAttribute("aria-label") || "");
});
console.log("TABS:", JSON.stringify(tabs));
const tabText = tabs.join(" | ");
for (const want of ["Mini", "Codex", "Claude", "OpenCode"])
  if (!tabText.includes(want)) fail += `tab row missing ${want}\n`;
for (const banned of ["Antigravity", "Auggie", "Cline", "Grok", "Kilo", "Kiro", "Copilot", "CodeBuddy"])
  if (tabText.includes(banned)) fail += `tab row shows uninstalled ${banned}\n`;
// OpenCode tab: the regression (was "No sessions for this CLI")
const ocTab = page.locator("[data-testid='history-sidebar']:visible button[aria-label^='OpenCode']").first();
if (!(await ocTab.count())) fail += "OpenCode tab not found\n";
else {
  await ocTab.click();
  await page.waitForFunction(() =>
    (document.body?.textContent || "").includes("history alpha seeded"), { timeout: 30000 })
    .catch(() => { fail += "OpenCode tab does not list seeded session\n"; });
  await page.waitForTimeout(1200);
  t = await text();
  if (t.includes("No sessions for this CLI")) fail += "OpenCode tab still empty-state\n";
  await shot("02-history-opencode");
}
// search filters within the tab
const search = page.locator("[data-testid='history-sidebar']:visible input[aria-label='Search history']").first();
await search.fill("beta");
await page.waitForTimeout(2500);
t = await text();
const sidebarText = await page.evaluate(() =>
  [...document.querySelectorAll("[data-testid='history-sidebar']")]
    .find(el => el.offsetParent !== null)?.textContent || "");
if (!sidebarText.includes("history beta seeded")) fail += "search lost beta\n";
if (sidebarText.includes("history alpha seeded")) fail += "search did not filter alpha\n";
await shot("03-history-search");
await search.fill("");
await page.waitForTimeout(2500);
// click opens the session
const row = page.locator("[data-testid='history-thread-list'] [aria-label^='Open']").first();
const anyRow = page.getByText("history alpha seeded").last();
if (await anyRow.count()) { await anyRow.click(); await page.waitForTimeout(3500); }
else fail += "alpha row not clickable\n";
await shot("04-history-opened");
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
    cache = os.path.expanduser("~/.cache/cxu-history")
    os.makedirs(cache, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="cxu-history-", dir=cache)
    home = os.path.join(tmp, "home")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest)
    proj = os.path.join(tmp, "proj"); os.makedirs(proj)
    shutil.copy(asset, os.path.join(dest, "index.html"))
    # exactly two external CLIs installed
    fakebin = os.path.join(tmp, "bin"); os.makedirs(fakebin)
    for name in ("codex", "claude"):
        path = os.path.join(fakebin, name)
        with open(path, "w") as f:
            f.write("#!/bin/sh\nexit 0\n")
        os.chmod(path, 0o755)
    port = free_port()
    token = "history-check-token-1234567890"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    env = dict(os.environ, HOME=home,
               OPENCODE_SERVER_PASSWORD="history-pass",
               PATH=fakebin + ":/usr/bin:/bin",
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
                    b"opencode:history-pass").decode()
            req = urllib.request.Request(
                f"http://127.0.0.1:{port}{path}", method=method,
                data=json.dumps(body).encode() if body is not None else None,
                headers=headers)
            try:
                with urllib.request.urlopen(req, timeout=15) as r:
                    raw = r.read()
                    return r.status, json.loads(raw) if raw else {}
            except urllib.error.HTTPError as e:
                raw = e.read()
                return e.code, json.loads(raw) if raw else {}

        # installations contract: only codex+claude external
        st, inst = api("/api/cli/installations")
        data = inst.get("data", {})
        installed = sorted(k for k, v in data.items()
                           if v.get("installations"))
        print("INSTALLED:", installed)
        assert installed == ["claude", "codex", "opencode"], installed

        # seed two sessions in the TUI store via native API
        for title in ("history alpha seeded", "history beta seeded"):
            st, created = api("/api/session", method="POST", basic=True,
                              body={"location": {"directory": proj},
                                    "title": title})
            print("create", title, st, json.dumps(created)[:200])
            sid = (created.get("data") or created).get("id")
            assert sid, created
            st, _ = api(f"/api/session/{sid}", method="PATCH", basic=True,
                        body={"title": title})
            print("title patch", st)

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
            ["node", "flow.mjs", f"http://127.0.0.1:{port}", shots],
            cwd=js, timeout=240, env=benv)
        print("shots:", shots)
        if r.returncode != 0:
            return 1
        print("HISTORY CHECK OK")
        return 0
    finally:
        proc.terminate()
        stop_backend(backend_proc)

if __name__ == "__main__":
    sys.exit(main())
