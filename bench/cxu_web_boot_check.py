#!/usr/bin/env python3
"""cxu-web browser boot gate (user 2026-12-30: run a browser
before publishing; 0.1.233 React-not-defined and 0.1.234
.map-of-undefined both shipped because boot was only checked
against mock APIs).

Starts the real binary's serve with an isolated HOME, the
cxu plugin package installed (copied front-end asset +
web-backend back-end process, user 2027-01-01: both live
in the cxu package, core only reverse-proxies), spawns the
back-end like /cxu-web on does, then loads /cxu-web in a
real Chromium browser (Playwright,
real HTTP to the real serve -- no mocked API shapes, user
2026-12-30: use the real browser, not jsdom) and asserts the
workbench main UI renders with no error boundary.

Usage: python3 bench/cxu_web_boot_check.py <path-to-opencode>
Requires node + npm (playwright-core + chromium installed into a temp dir).
Exit 0 only if main UI markers render and no UI-RENDER /
could-not-start text appears.
"""
import json, os, shutil, socket, subprocess, sys, tempfile, time
import urllib.request, urllib.error

BOOT_MJS = r"""
import { chromium } from "playwright-core";
const base = process.argv[2], token = process.argv[3];
const browser = await chromium.launch({ args: ["--no-sandbox"] });
const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
const errors = [];
page.on("pageerror", e => errors.push("pageerror: " + e.message));
page.on("console", m => { if (m.type() === "error") errors.push("console: " + m.text().slice(0, 300)); });
await page.goto(`${base}/cxu-web?token=${token}`, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForFunction(() => {
  const t = document.getElementById("root")?.textContent || "";
  return t.includes("What should we build?") || t.includes("could not start");
}, { timeout: 45000 }).catch(() => {});
await page.waitForTimeout(3000);
const text = await page.evaluate(() =>
  (document.getElementById("root")?.textContent || "").replace(/\s+/g, " ").slice(0, 800));
console.log("ROOT:", text);
const bad = /could not start|UI-RENDER/.test(text)
  || errors.some(e => /UI-RENDER|Cannot read properties|is not defined/.test(e));
const ok = !bad && text.includes("New Chat") && text.includes("What should we build?");
console.log(ok ? "BOOT OK (real chromium)" : "BOOT FAIL");
if (!ok) console.log("ERRORS:", errors.slice(0, 5).join("\n"));
await browser.close();
process.exit(ok ? 0 : 1);
"""

def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]; s.close(); return port

def main():
    binary = os.path.abspath(sys.argv[1])
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    asset = os.path.join(repo, "plugins/cxu/web/assets/index.html")
    if not os.path.exists(asset):
        print("missing cxu web asset", asset); return 1
    tmp = tempfile.mkdtemp(prefix="cxu-boot-")
    home = os.path.join(tmp, "home")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest); os.makedirs(os.path.join(tmp, "proj"))
    shutil.copy(asset, os.path.join(dest, "index.html"))
    backend = os.path.join(repo, "plugins/cxu/web-backend")
    if not os.path.exists(backend):
        # CI builds plugin packages before this gate, which
        # leaves the binary in-tree; build it here otherwise.
        subprocess.run(["bash", "plugins/cxu/build.sh"], cwd=repo,
                       check=False)
    if not os.path.exists(backend):
        print("missing cxu web-backend binary (build plugins/cxu first)")
        return 1
    shutil.copy(backend, os.path.join(cfg, "plugins/cxu/web-backend"))
    os.chmod(os.path.join(cfg, "plugins/cxu/web-backend"), 0o755)
    port = free_port()
    token = "bootchecktoken0123456789abcdef"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    env = dict(os.environ, HOME=home, OPENCODE_SERVER_PASSWORD="bootpw",
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    benv = dict(env, PLUGIN_WEB_HOST_PORT=str(port),
                PLUGIN_WEB_PARENT_PID=str(os.getpid()))
    backend_proc = subprocess.Popen(
        [os.path.join(cfg, "plugins/cxu/web-backend")],
        cwd=os.path.join(tmp, "proj"), env=benv,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    proc = subprocess.Popen([binary, "serve", "--port", str(port)],
                            cwd=os.path.join(tmp, "proj"), env=env,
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
            print("serve did not come up")
            proc.terminate()
            try: print(proc.stdout.read().decode()[-2000:])
            except Exception: pass
            return 1
        js = os.path.join(tmp, "js"); os.makedirs(js)
        with open(os.path.join(js, "boot.mjs"), "w") as f: f.write(BOOT_MJS)
        subprocess.run(["npm", "init", "-y"], cwd=js, check=True,
                       stdout=subprocess.DEVNULL)
        subprocess.run(["npm", "i", "playwright-core", "--no-audit", "--no-fund"],
                       cwd=js, check=True, stdout=subprocess.DEVNULL)
        benv = dict(os.environ, PLAYWRIGHT_BROWSERS_PATH=os.path.join(tmp, "browsers"))
        subprocess.run(["npx", "playwright-core", "install", "chromium-headless-shell"],
                       cwd=js, check=True, env=benv, stdout=subprocess.DEVNULL)
        r = subprocess.run(["node", "boot.mjs", f"http://127.0.0.1:{port}", token],
                           cwd=js, timeout=180, env=benv)
        return r.returncode
    finally:
        proc.terminate()
        backend_proc.terminate()
        try: proc.wait(timeout=5)
        except Exception: proc.kill()
        try: backend_proc.wait(timeout=5)
        except Exception: backend_proc.kill()

if __name__ == "__main__":
    sys.exit(main())
