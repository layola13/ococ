#!/usr/bin/env python3
"""cxu-web browser boot gate (user 2026-12-30: run a browser
before publishing; 0.1.233 React-not-defined and 0.1.234
.map-of-undefined both shipped because boot was only checked
against mock APIs).

Starts the real binary's serve with an isolated HOME, the
repo's copied cxu front-end asset installed as the cxu
plugin, then loads /cxu-web in a DOM (jsdom, real HTTP to
the real serve -- no mocked API shapes) and asserts the
workbench main UI renders with no error boundary.

Usage: python3 bench/cxu_web_boot_check.py <path-to-opencode>
Requires node + npm (jsdom installed into a temp dir).
Exit 0 only if main UI markers render and no UI-RENDER /
could-not-start text appears.
"""
import json, os, shutil, socket, subprocess, sys, tempfile, time
import urllib.request

BOOT_MJS = r"""
import { JSDOM, VirtualConsole } from "jsdom";
const base = process.argv[2], token = process.argv[3];
let res = await fetch(`${base}/cxu-web?token=${token}`, { redirect: "manual" });
const cookie = (res.headers.getSetCookie?.() || []).map(c => c.split(";")[0]).join("; ");
if (!cookie) { console.log("BOOT FAIL: no session cookie from token entry"); process.exit(1); }
res = await fetch(`${base}/cxu-web`, { headers: { cookie } });
const html = await res.text();
const vc = new VirtualConsole(); const errors = [];
vc.on("jsdomError", e => errors.push(String(e.detail?.stack || e.message)));
vc.on("error", (...a) => errors.push(a.map(x => x?.stack || String(x)).join(" | ")));
const dom = new JSDOM(html, { url: `${base}/cxu-web`, runScripts: "dangerously",
  resources: "usable", pretendToBeVisual: true, virtualConsole: vc,
  beforeParse(window) {
    window.matchMedia = window.matchMedia || (q => ({ matches: false, media: q,
      addEventListener() {}, removeEventListener() {}, addListener() {}, removeListener() {} }));
    window.ResizeObserver = class { observe() {} unobserve() {} disconnect() {} };
    window.IntersectionObserver = class { observe() {} unobserve() {} disconnect() {} };
    window.scrollTo = () => {};
    window.HTMLCanvasElement.prototype.getContext = () => null;
    window.fetch = (url, opts = {}) => {
      const u = new URL(url, base).toString();
      opts.headers = { ...(opts.headers || {}), cookie }; delete opts.signal;
      return fetch(u, opts);
    };
    window.WebSocket = WebSocket;
  } });
const deadline = Date.now() + 30000; let text = "";
while (Date.now() < deadline) {
  await new Promise(r => setTimeout(r, 1000));
  const root = dom.window.document.getElementById("root");
  text = (root?.textContent || "").replace(/\s+/g, " ");
  if (/could not start|UI-RENDER/.test(text)) break;
  if (text.includes("New Chat") && text.includes("What should we build?")) break;
}
console.log("ROOT:", text.slice(0, 600));
const bad = /could not start|UI-RENDER|Cannot read properties/.test(text)
  || errors.some(e => /UI-RENDER|Cannot read properties|is not defined/.test(e));
const ok = !bad && text.includes("New Chat") && text.includes("What should we build?");
console.log(ok ? "BOOT OK" : "BOOT FAIL");
if (!ok) console.log("ERRORS:", errors.slice(0, 5).join("\n---\n"));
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
    port = free_port()
    token = "bootchecktoken0123456789abcdef"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    env = dict(os.environ, HOME=home, OPENCODE_SERVER_PASSWORD="bootpw")
    proc = subprocess.Popen([binary, "serve", "--port", str(port)],
                            cwd=os.path.join(tmp, "proj"), env=env,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(60):
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{port}/cxu-web", timeout=2)
                break
            except Exception:
                time.sleep(0.5)
        else:
            print("serve did not come up"); return 1
        js = os.path.join(tmp, "js"); os.makedirs(js)
        with open(os.path.join(js, "boot.mjs"), "w") as f: f.write(BOOT_MJS)
        subprocess.run(["npm", "init", "-y"], cwd=js, check=True,
                       stdout=subprocess.DEVNULL)
        subprocess.run(["npm", "i", "jsdom", "--no-audit", "--no-fund"],
                       cwd=js, check=True, stdout=subprocess.DEVNULL)
        r = subprocess.run(["node", "boot.mjs", f"http://127.0.0.1:{port}", token],
                           cwd=js, timeout=120)
        return r.returncode
    finally:
        proc.terminate()
        try: proc.wait(timeout=5)
        except Exception: proc.kill()

if __name__ == "__main__":
    sys.exit(main())
