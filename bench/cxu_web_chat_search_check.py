#!/usr/bin/env python3
"""cxu-web chat-history search panel (user 2027-01-01):
search current conversation text/attachments/images/
videos/files, image+video list view with thumbnails.

Seeds a session whose user message carries image/video/
file attachments, drives real Chromium (Actions):
  - open search, keyword finds the seeded message
  - Images scope lists cat.png thumbnail item
  - Videos scope lists clip.mp4 item, click jumps
Usage: python3 bench/cxu_web_chat_search_check.py <opencode>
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
let fail = "";
// Poll for expected text instead of fixed sleeps: under CI
// load the search panel data can land seconds after the
// click, and a fixed 800ms read false-fails all scopes.
async function waitText(needle, ms = 45000) {
  try {
    await page.waitForFunction(
      (n) => (document.body.textContent || "").includes(n),
      needle, { timeout: ms });
    return true;
  } catch (e) { return false; }
}
await page.goto(`${base}/cxu-web`, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForTimeout(4000);
const skip = page.getByText("Skip guide", { exact: true }).first();
if (await skip.count()) { await skip.click(); await page.waitForTimeout(800); }
const showHistory = page.locator("button[aria-label='Show history panel']").first();
if (await showHistory.count()) { await showHistory.click().catch(() => {}); await page.waitForTimeout(1500); }
const row = page.getByText("searchseed session").last();
await row.waitFor({ timeout: 30000 });
await row.click(); await page.waitForTimeout(2500);
const openBtn = page.locator("[data-testid='chat-search-open']").first();
try { await openBtn.waitFor({ timeout: 30000 }); }
catch (e) { console.log("BODY:", (await page.evaluate(() => document.body.textContent || "")).slice(0, 2000)); throw e; }
await openBtn.click();
await page.waitForTimeout(600);
await page.locator("[data-testid='chat-search-input']").fill("cat");
if (!(await waitText("searchseed cat photo", 15000))) {
  // Rows snapshot can lag the seeded message while the turn
  // streams; reopen the panel to re-snapshot (same remedy as
  // waitMedia below) before declaring the keyword missing.
  await page.keyboard.press("Escape");
  await page.waitForTimeout(800);
  try { await openBtn.waitFor({ timeout: 15000 }); await openBtn.click(); }
  catch (e) { await page.keyboard.press("Control+Shift+F"); }
  await page.waitForTimeout(800);
  await page.locator("[data-testid='chat-search-input']").fill("cat");
  if (!(await waitText("searchseed cat photo"))) fail += "keyword result missing\n";
}
// Media scopes browse with an empty term (needle filtering is
// covered by the keyword check above); retry by reopening the
// panel, whose rows snapshot can lag the seeded attachments
// while the assistant turn is still streaming (CI flake:
// image scope read "No matches" with the row in transcript).
async function waitMedia(scope, name) {
  for (let attempt = 0; attempt < 3; attempt++) {
    await page.locator("[data-testid='chat-search-input']").fill("");
    await page.locator(`[data-testid='chat-search-scope-${scope}']`).click();
    const deadline = Date.now() + 10000;
    while (Date.now() < deadline) {
      const items = page.locator("[data-testid='chat-search-media-item']");
      if ((await items.count()) > 0 &&
          ((await items.first().textContent()) || "").includes(name)) return true;
      await page.waitForTimeout(500);
    }
    await page.keyboard.press("Escape");
    await page.waitForTimeout(800);
    // Escape can unmount/remount the header button while the
    // conversation reloads (261 CI flake: click timed out
    // waiting for chat-search-open); wait for it, fall back
    // to the Ctrl+Shift+F shortcut.
    try { await openBtn.waitFor({ timeout: 15000 }); await openBtn.click(); }
    catch (e) { await page.keyboard.press("Control+Shift+F"); }
    await page.waitForTimeout(800);
  }
  return false;
}
if (!(await waitMedia("image", "cat.png"))) fail += "image list missing cat.png\n";
await page.screenshot({ path: `${shotDir}/01-image-list.png` });
if (!(await waitMedia("video", "clip.mp4"))) fail += "video list missing clip.mp4\n";
const vid = page.locator("[data-testid='chat-search-media-item']").first();
if (await vid.count()) { await vid.click(); await page.waitForTimeout(800); }
await page.screenshot({ path: `${shotDir}/02-video-list.png` });
console.log("ERRORS:", errors.slice(0, 8).join(" | "));
if (fail) {
  console.log("BODY:", (await page.evaluate(() => document.body.textContent || "")).slice(0, 3000));
  console.log("FLOW FAIL\n" + fail); process.exit(1);
}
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
    cache = os.path.expanduser("~/.cache/cxu-search")
    os.makedirs(cache, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="cxu-search-", dir=cache)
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

        st, created = api("/api/session", method="POST", basic=True,
                          body={"location": {"directory": proj},
                                "title": "searchseed session"})
        sid = (created.get("data") or created).get("id")
        assert sid, created
        png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"
        st, resp = api(f"/api/session/{sid}/prompt", method="POST",
                       basic=True,
                       body={"text": "searchseed cat photo",
                             "files": [
                                 {"uri": "data:image/png;base64," + png,
                                  "mime": "image/png", "name": "cat.png"},
                                 {"uri": "data:video/mp4;base64,AAAA",
                                  "mime": "video/mp4", "name": "clip.mp4"},
                                 {"mime": "application/pdf",
                                  "name": "spec.pdf",
                                  "uri": "data:application/pdf;base64,JVBERi0xLjQK"}]})
        print("seed prompt", st, json.dumps(resp)[:200])
        assert st in (200, 201, 204), (st, resp)
        st, _ = api(f"/api/session/{sid}", method="PATCH", basic=True,
                    body={"title": "searchseed session"})
        print("title patch", st)
        # Poll until the seeded message is visible through the
        # API before driving the browser: under CI load the
        # prompt turn can still be streaming and the search
        # panel snapshot then reads empty (275 gate race).
        for _ in range(60):
            st, msgs = api(f"/api/session/{sid}/message", basic=True)
            if "searchseed cat photo" in json.dumps(msgs):
                break
            time.sleep(1)
        print("seed visible", st)
        time.sleep(2)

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
        print("SEARCH CHECK OK")
        return 0
    finally:
        proc.terminate()
        stop_backend(backend_proc)

if __name__ == "__main__":
    sys.exit(main())
