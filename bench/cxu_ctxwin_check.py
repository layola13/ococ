#!/usr/bin/env python3
"""cxu group Context window real-flow check (user 2026-12-29).

Isolated HOME, cxu plugin installed, one relay group seeded.
Drives the real TUI in a pty: /cxu-replay -> provider -> group
panel shows Context window row (empty/0 = model default) ->
set 258000 -> row shows 258000 and synced opencode.json model
limit.context = 258000 (compaction ceiling follows limit) ->
set 0 -> field dropped, limit gone (model default).
Build main + cxu plugin first; CXU_BUILD = plugin build dir.
"""
import fcntl, json, os, pty, re, select, shutil, struct, subprocess
import sys, tempfile, termios, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
CXU_BUILD = os.environ.get("CXU_BUILD", os.path.join(ROOT, "plugins/cxu"))
failures = []


def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label
          + ((" :: " + str(detail)) if detail and not cond else ""))
    if not cond:
        failures.append(label)
    sys.stdout.flush()


def main():
    home = tempfile.mkdtemp(prefix="cxu-ctxwin-home-")
    proj = tempfile.mkdtemp(prefix="cxu-ctxwin-proj-")
    cfgdir = os.path.join(home, ".config", "opencode")
    plugdir = os.path.join(cfgdir, "plugin", "cxu")
    os.makedirs(plugdir)
    for part in ["server", "tui", "frontend", "cxu"]:
        shutil.copy(os.path.join(CXU_BUILD, part), os.path.join(plugdir, part))
        os.chmod(os.path.join(plugdir, part), 0o755)
    locales = os.path.join(ROOT, "plugins/cxu/locales")
    if os.path.isdir(locales):
        shutil.copytree(locales, os.path.join(plugdir, "locales"))
    with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
        json.dump({"permission": {"shell": "allow", "bash": "allow"}}, f)
    store = {"providers": [{
        "id": "relay1", "name": "relay1",
        "baseUrl": "http://127.0.0.1:9/v1", "apiKey": "sk-test",
        "groups": [{"id": "default", "name": "default",
                    "status": "enabled", "keys": ["sk-test"],
                    "models": ["m1"],
                    "responseProtocol": "openai-response"}]}]}
    with open(os.path.join(cfgdir, "cxu.json"), "w") as f:
        json.dump(store, f)
    subprocess.run(["git", "init", "-q", proj], check=False)
    env = dict(os.environ, HOME=home, TERM="xterm-256color",
               OPENCODE_CONFIG_DIR=cfgdir,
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

    def synced_limit():
        try:
            with open(os.path.join(cfgdir, "opencode.json")) as f:
                cfg = json.load(f)
        except Exception:
            return None
        for pid, prov in (cfg.get("provider") or {}).items():
            if pid.startswith("cxu-"):
                model = (prov.get("models") or {}).get("m1") or {}
                return (model.get("limit") or {}).get("context")
        return None

    def stored_ctx():
        with open(os.path.join(cfgdir, "cxu.json")) as f:
            data = json.load(f)
        return data["providers"][0]["groups"][0].get("contextWindow")

    try:
        pump(8)  # first frame + lazy plugin load
        send("/cxu-replay")
        pump(2)
        send("\r")
        pump(2)
        send("\r")
        check("relay panel", wait_for("relay1", 20), plain()[-600:])
        # provider row -> group list -> group panel: Enter through
        for _ in range(4):
            send("\r")
            pump(2)
            if "Context window" in plain():
                break
        check("group panel Context window row",
              wait_for("Context window", 15), plain()[-800:])
        check("empty/0 default note", "model default" in plain())
        # search-filter to the row and open it
        send("Context window")
        pump(1.5)
        send("\r")
        check("prompt default hint",
              wait_for("Leave empty or use 0", 15), plain()[-600:])
        send("258000\r")
        pump(3)
        check("stored contextWindow 258000", stored_ctx() == 258000,
              stored_ctx())
        deadline = time.time() + 20
        while time.time() < deadline and synced_limit() != 258000:
            pump(0.5)
        check("synced limit.context 258000", synced_limit() == 258000,
              synced_limit())
        check("row shows 258000", wait_for("258000", 10))
        # clear with 0 -> model default
        send("Context window")
        pump(1.5)
        send("\r")
        pump(2)
        send("\x15")  # ctrl-u clear prefilled value
        send("0\r")
        pump(3)
        check("0 drops field", stored_ctx() is None, stored_ctx())
        deadline = time.time() + 20
        while time.time() < deadline and synced_limit() is not None:
            pump(0.5)
        check("limit removed after 0", synced_limit() is None,
              synced_limit())
    finally:
        try:
            proc.terminate()
        except Exception:
            pass
    print("FAILURES:", failures if failures else "none")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
