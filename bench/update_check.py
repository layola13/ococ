#!/usr/bin/env python3
"""Mock ococ Release: /update check, all, specified version, rollback.
Usage: update_check.py <ococ-binary>"""
import io, os, subprocess, sys, tarfile, tempfile, threading
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

BIN = os.path.abspath(sys.argv[1])
PLAT = "linux-x64"
VER = "0.1.253"
TAG = f"v2.6.6-{VER}"
PLUGINS = ["cxu", "cxu-savmtool", "cxu-web", "swarm", "savm-safe",
           "priten-rule", "openairouter"]
broken = {"main": False}

def tgz(files):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for name, content in files.items():
            data = content.encode()
            info = tarfile.TarInfo(name)
            info.size = len(data)
            info.mode = 0o755
            tar.addfile(info, io.BytesIO(data))
    return buf.getvalue()

def script(ver):
    return f"#!/bin/sh\necho {ver}\n"

ASSETS = {
    f"opencode-{PLAT}.tar.gz": tgz({"opencode": script(VER),
                                    "sqrequest": script("sq")}),
    f"opencode-{PLAT}-lite16m.tar.gz": tgz({"opencode": script(VER)}),
    f"opencode-{PLAT}-lite10m.tar.gz": tgz({"opencode": script(VER)}),
}
for p in PLUGINS:
    ASSETS[f"{p}-plugin-{VER}-{PLAT}.tgz"] = tgz(
        {f"{p}/VERSION": VER + "\n", f"{p}/run": script(p)})

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass
    def do_GET(self):
        if self.path == "/releases/latest":
            self.send_response(302)
            self.send_header("Location", f"/releases/tag/{TAG}")
            self.end_headers()
        elif self.path.startswith("/releases/download/"):
            if f"/releases/download/{TAG}/" not in self.path:
                self.send_response(404); self.end_headers(); return
            name = self.path.rsplit("/", 1)[-1]
            if broken["main"] and name == f"opencode-{PLAT}.tar.gz":
                body = tgz({"opencode": "#!/bin/sh\nexit 3\n"})
            else:
                body = ASSETS.get(name)
            if body is None:
                self.send_response(404); self.end_headers(); return
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.path.startswith("/releases/tag/"):
            self.send_response(200); self.end_headers()
            self.wfile.write(b"release")
        else:
            self.send_response(404); self.end_headers()

server = HTTPServer(("127.0.0.1", 0), Handler)
port = server.server_address[1]
threading.Thread(target=server.serve_forever, daemon=True).start()

tmp = Path(tempfile.mkdtemp(prefix="ococ-update-check-"))
bindir, confdir = tmp / "bin", tmp / "config"
bindir.mkdir(); confdir.mkdir()
(bindir / "opencode").write_text(script("0.1.252"))
(bindir / "opencode").chmod(0o755)
old_plugin = confdir / "plugin" / "cxu"
old_plugin.mkdir(parents=True)
(old_plugin / "VERSION").write_text("0.1.200\n")

env = dict(os.environ,
           OCOC_UPDATE_BASE_URL=f"http://127.0.0.1:{port}",
           OCOC_UPDATE_BIN_DIR=str(bindir),
           OCOC_UPDATE_CONFIG_DIR=str(confdir),
           OCOC_UPDATE_CURRENT="0.1.252",
           HOME=str(tmp))

def run_cli(*args):
    return subprocess.run([BIN, *args], env=env, capture_output=True,
                          text=True, timeout=120)

# specified version that does not exist -> failure, old kept
r = run_cli("upgrade", "0.1.999")
assert r.returncode != 0, r.stdout + r.stderr
assert "0.1.252" in (bindir / "opencode").read_text(), "rollback kept old"

# broken new binary -> verify fails, rollback
broken["main"] = True
r = run_cli("upgrade")
assert r.returncode != 0, r.stdout + r.stderr
assert "0.1.252" in (bindir / "opencode").read_text(), "broken rollback"
broken["main"] = False

# full upgrade to latest
r = run_cli("upgrade")
assert r.returncode == 0, r.stdout + r.stderr
assert VER in (bindir / "opencode").read_text()
assert (bindir / "ococ16").exists() and (bindir / "ococ10").exists()
assert (bindir / "sqrequest").exists()
assert (bindir / "ococ").exists()
# TUI pty: /update check then /update all (plugins + singular cleanup)
import pty, select, time, fcntl, termios, struct
proj = tmp / "proj"; proj.mkdir()
pid, fd = pty.fork()
if pid == 0:
    os.chdir(proj)
    os.execve(os.path.abspath(BIN), [BIN], dict(env, TERM="xterm-256color"))
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
out = b""
def drain(seconds):
    global out
    end = time.time() + seconds
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                break
            if not chunk:
                break
            out += chunk
drain(6)
os.write(fd, b"/update check\r")
drain(6)
os.write(fd, b"/update all\r")
for _ in range(30):
    drain(2)
    if (confdir / "plugins" / "cxu" / "VERSION").exists():
        break
drain(3)
os.write(fd, b"\x03")
drain(2)
try:
    os.kill(pid, 9)
except ProcessLookupError:
    pass
text = out.decode("utf-8", "replace")
assert "0.1.252 -> 0.1.253" in text, text[-3000:]
for p in PLUGINS:
    v = (confdir / "plugins" / p / "VERSION").read_text().strip()
    assert v == VER, (p, v)
assert not (confdir / "plugin" / "cxu").exists(), "singular residue cleaned"
print("UPDATE CHECK OK", tmp)
