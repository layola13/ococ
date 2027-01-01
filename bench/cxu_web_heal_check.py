#!/usr/bin/env python3
"""cxu-web fake-on / self-heal real-flow check (user 2026-12-29).

Screenshot: /cxu-web status said on + url while serve was not
listening. Isolated HOME, cxu-web plugin installed, real TUI
in a pty: /cxu-web on <port> -> URL answers HTTP -> kill the
spawned serve -> /cxu-web status restarts it (self-heal) ->
kill again, hold the port with a non-ococ listener ->
/cxu-web on fails explicitly and the state file is NOT left
enabled (no fake on).
Build main + cxu-web plugin first.
"""
import fcntl, json, os, pty, re, select, shutil, socket, struct
import subprocess, sys, tempfile, termios, time, urllib.request
import urllib.error

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
PLUGIN = os.environ.get("CXU_WEB_BUILD", os.path.join(ROOT, "plugins/cxu-web"))
sys.path.insert(0, HERE)
from cxu_web_harness import install_cxu_plugin
PORT = 4399
failures = []


def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label
          + ((" :: " + str(detail)) if detail and not cond else ""))
    if not cond:
        failures.append(label)
    sys.stdout.flush()


def http_code(path):
    try:
        with urllib.request.urlopen(
                "http://127.0.0.1:%d%s" % (PORT, path), timeout=3) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code
    except Exception:
        return None


def kill_serve():
    subprocess.run(["pkill", "-f", "serve --port %d" % PORT],
                   check=False)
    for _ in range(25):
        if http_code("/cxu-web/api/status") is None:
            return
        time.sleep(0.2)


def main():
    home = tempfile.mkdtemp(prefix="cxu-web-heal-home-")
    proj = tempfile.mkdtemp(prefix="cxu-web-heal-proj-")
    cfgdir = os.path.join(home, ".config", "opencode")
    # 0.1.253: /cxu-web lives in the cxu plugin package
    # (front end + web-backend); the old cxu-web shim layout
    # no longer registers the command.
    if install_cxu_plugin(ROOT, cfgdir) is None:
        return 1
    with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
        json.dump({"permission": {"shell": "allow", "bash": "allow"}}, f)
    subprocess.run(["git", "init", "-q", proj], check=False)
    env = dict(os.environ, HOME=home, TERM="xterm-256color",
               OPENCODE_CONFIG_DIR=cfgdir, OCOC_BIN=MAIN,
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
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
            if r:
                try:
                    chunk = os.read(master, 65536)
                except OSError:
                    break
                if not chunk:
                    break
                screen += chunk

    def plain():
        text = screen.decode("utf-8", "replace")
        text = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", text)
        text = re.sub(r"\x1b\][^\x07]*\x07", "", text)
        return text

    def wait_for(needle, timeout=30):
        end = time.time() + timeout
        while time.time() < end:
            if needle in plain():
                return True
            pump(0.5)
        return needle in plain()

    def send(text):
        os.write(master, text.encode())

    def state_enabled():
        try:
            with open(os.path.join(cfgdir, "cxu-web.json")) as f:
                return json.load(f).get("enabled")
        except Exception:
            return None

    def slash(cmd):
        send(cmd)
        pump(1.5)
        send("\r")
        pump(3)

    try:
        pump(8)
        slash("/cxu-web on %d" % PORT)
        check("on shows url", wait_for("127.0.0.1:%d/cxu-web" % PORT, 20),
              plain()[-800:])
        code = http_code("/cxu-web")
        check("url answers HTTP (200/302/401)", code in (200, 302, 401), code)
        check("state enabled", state_enabled() is True, state_enabled())
        send("\x1b")  # dismiss dialog
        pump(1.5)

        kill_serve()
        check("serve down after kill",
              http_code("/cxu-web/api/status") is None)
        slash("/cxu-web status")
        # status dialog shows; the heal itself is proven by
        # the URL answering again below (note wording changed
        # with the plugin-package move, no "restarted" text).
        check("status self-heals (status dialog)",
              wait_for("cxu-web status", 25), plain()[-800:])
        code = http_code("/cxu-web")
        check("url answers again after heal", code in (200, 302, 401), code)
        send("\x1b")
        pump(1.5)
        send("\x1b")
        pump(1.5)

        # port held by a non-ococ listener: on must fail, no fake on
        kill_serve()
        dummy = socket.socket()
        dummy.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        dummy.bind(("127.0.0.1", PORT))
        dummy.listen(1)
        slash("/cxu-web on %d" % PORT)
        check("occupied port: explicit NOT turned on",
              wait_for("NOT turned on", 60), plain()[-800:])
        check("state rolled back to off", state_enabled() is False,
              state_enabled())
        dummy.close()
    finally:
        kill_serve()
        try:
            proc.terminate()
        except Exception:
            pass
    print("FAILURES:", failures if failures else "none")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
