#!/usr/bin/env python3
"""cxu-web stale-serve upgrade + local auto-login check.

User 2026-12-30: upgraded to 0.1.239, /cxu-web on reused the
pre-upgrade serve (old .map boot crash), then login password /
Member login screens, and could not copy the token.

Scenario: fake pre-0.1.240 serve holds the port (status has no
version/build identity) -> real TUI pty /cxu-web on must kill
it and respawn the current binary -> plain /cxu-web (no token,
no password) auto-redirects through token exchange ->
/api/session is the local admin -> real Chromium renders the
workbench with no login screen.
Build main + cxu-web plugin first.
"""
import fcntl, http.cookiejar, json, os, pty, re, select, shutil, socket
import struct, subprocess, sys, tempfile, termios, time
import urllib.request, urllib.error

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
PLUGIN = os.environ.get("CXU_WEB_BUILD", os.path.join(ROOT, "plugins/cxu-web"))
# Current internal version from lib/cli.ml (bump-proof: the stale
# scenario is a pre-identity serve, the respawn must report the
# binary's own version, whatever it is this release).
VERSION = re.search(r"opencode-fast ([0-9.]+)",
                    open(os.path.join(ROOT, "lib/cli.ml")).read()).group(1)
failures = []

def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label + ((" :: " + str(detail)) if detail and not cond else ""))
    if not cond: failures.append(label)
    sys.stdout.flush()

def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]; s.close(); return port

FAKE_OLD = r'''
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
port = int(sys.argv[sys.argv.index("--port") + 1])
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        if self.path.startswith("/cxu-web?token="):
            self.send_response(302)
            self.send_header("Location", "/cxu-web")
            self.send_header("Set-Cookie", "opencode_session_%d=old; Path=/" % port)
            self.end_headers()
        elif self.path == "/cxu-web/api/status":
            if "opencode_session" in (self.headers.get("Cookie") or ""):
                body = b'{"enabled":true,"port":%d}' % port
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers(); self.wfile.write(body)
            else:
                self.send_response(401); self.end_headers()
        elif self.path == "/cxu-web":
            body = b"OLD BUILD map crash"
            self.send_response(200); self.send_header("Content-Length", str(len(body)))
            self.end_headers(); self.wfile.write(body)
        else:
            self.send_response(404); self.end_headers()
HTTPServer(("127.0.0.1", port), H).serve_forever()
'''

BOOT_MJS = r"""
import { chromium } from "playwright-core";
const base = process.argv[2];
const browser = await chromium.launch({ args: ["--no-sandbox"] });
const page = await browser.newPage({ viewport: { width: 1440, height: 900 } });
const errors = [];
page.on("pageerror", e => errors.push(e.message));
await page.goto(`${base}/cxu-web`, { waitUntil: "domcontentloaded", timeout: 60000 });
await page.waitForFunction(() => {
  const t = document.getElementById("root")?.textContent || "";
  return t.includes("What should we build?") || t.includes("could not start") || /Member login|成员登录/.test(t);
}, { timeout: 45000 }).catch(() => {});
await page.waitForTimeout(3000);
const text = await page.evaluate(() => (document.getElementById("root")?.textContent || "").replace(/\s+/g, " ").slice(0, 800));
console.log("ROOT:", text);
const bad = /could not start|UI-RENDER|Member login|成员登录/.test(text);
const ok = !bad && text.includes("New Chat") && text.includes("What should we build?");
console.log(ok ? "BOOT OK (real chromium, no token, no login)" : "BOOT FAIL");
if (!ok) console.log("ERRORS:", errors.slice(0, 5).join("\n"));
await browser.close();
process.exit(ok ? 0 : 1);
"""

def main():
    port = free_port()
    tmp = tempfile.mkdtemp(prefix="cxu-stale-")
    home = os.path.join(tmp, "home"); proj = os.path.join(tmp, "proj")
    cfgdir = os.path.join(home, ".config", "opencode")
    plugdir = os.path.join(cfgdir, "plugins", "cxu-web")
    assetdir = os.path.join(cfgdir, "plugins", "cxu", "web", "assets")
    os.makedirs(plugdir); os.makedirs(assetdir); os.makedirs(proj)
    for part in ["server", "tui"]:
        shutil.copy(os.path.join(PLUGIN, part), os.path.join(plugdir, part))
        os.chmod(os.path.join(plugdir, part), 0o755)
    with open(os.path.join(plugdir, "VERSION"), "w") as f: f.write(VERSION + "\n")
    shutil.copy(os.path.join(ROOT, "plugins/cxu/web/assets/index.html"),
                os.path.join(assetdir, "index.html"))
    with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
        json.dump({"permission": {"shell": "allow", "bash": "allow"}}, f)
    subprocess.run(["git", "init", "-q", proj], check=False)
    env = dict(os.environ, HOME=home, TERM="xterm-256color",
               OPENCODE_CONFIG_DIR=cfgdir, OCOC_BIN=MAIN,
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    fake_path = os.path.join(tmp, "fake_serve.py")
    with open(fake_path, "w") as f: f.write(FAKE_OLD)
    fake = subprocess.Popen([sys.executable, fake_path, "serve", "--port", str(port)],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(0.5)
    check("fake old serve up", fake.poll() is None)
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 140, 0, 0))
    proc = subprocess.Popen([MAIN], cwd=proj, env=env, stdin=slave,
                            stdout=slave, stderr=slave, close_fds=True)
    os.close(slave)
    screen = b""
    def pump(seconds):
        nonlocal screen
        end = time.time() + seconds
        while time.time() < end:
            r, _, _ = select.select([master], [], [], 0.2)
            if master in r:
                try: data = os.read(master, 65536)
                except OSError: break
                if not data: break
                screen += data
    def send(text):
        os.write(master, text.encode())
    try:
        pump(6)
        send("/cxu-web on %d\r" % port)
        pump(10)
        text = screen.decode("utf-8", "replace")
        check("dialog shows stale restarted", "stale serve restarted" in text or "Copy URL" in text, text[-2000:])
        check("fake old serve killed", fake.poll() is not None)
        # plain entry: no token, no password -> auto redirect + shell
        jar = http.cookiejar.CookieJar()
        opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
        with opener.open("http://127.0.0.1:%d/cxu-web" % port, timeout=5) as r:
            body = r.read().decode("utf-8", "replace")
            check("plain /cxu-web 200 shell", r.status == 200 and "OLD BUILD" not in body)
        with opener.open("http://127.0.0.1:%d/api/session" % port, timeout=5) as r:
            session = json.loads(r.read())
        check("session admin auto-login",
              session.get("authenticated") is True
              and session.get("loginRequired") is False
              and (session.get("user") or {}).get("role") == "admin"
              and bool(session.get("token")), session)
        with opener.open("http://127.0.0.1:%d/cxu-web/api/status" % port, timeout=5) as r:
            status = json.loads(r.read())
        check("status version current", status.get("version") == VERSION, status)
        # real chromium, plain URL
        js = os.path.join(tmp, "js"); os.makedirs(js)
        with open(os.path.join(js, "boot.mjs"), "w") as f: f.write(BOOT_MJS)
        subprocess.run(["npm", "init", "-y"], cwd=js, check=True, stdout=subprocess.DEVNULL)
        subprocess.run(["npm", "i", "playwright-core", "--no-audit", "--no-fund"],
                       cwd=js, check=True, stdout=subprocess.DEVNULL)
        benv = dict(os.environ, PLAYWRIGHT_BROWSERS_PATH=os.path.join(tmp, "browsers"))
        subprocess.run(["npx", "playwright-core", "install", "chromium-headless-shell"],
                       cwd=js, check=True, env=benv, stdout=subprocess.DEVNULL)
        r = subprocess.run(["node", "boot.mjs", "http://127.0.0.1:%d" % port],
                           cwd=js, timeout=180, env=benv)
        check("chromium boot no login", r.returncode == 0)
    finally:
        try: send("\x1b")
        except Exception: pass
        pump(1)
        proc.terminate()
        try: proc.wait(timeout=5)
        except Exception: proc.kill()
        subprocess.run(["pkill", "-f", "serve --port %d" % port], check=False)
        if fake.poll() is None: fake.kill()
    print("FAILURES:", failures if failures else "none")
    return 1 if failures else 0

if __name__ == "__main__":
    sys.exit(main())
