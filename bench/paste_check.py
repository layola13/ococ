#!/usr/bin/env python3
"""Bracketed-paste freeze check (user 2026-12-29: Ctrl+Shift+V,
20-40 lines freeze >=3min). Pty drives real TUI, sends
ESC[200~ ... ESC[201~ with N lines, measures time until the
composer shows the folded [Pasted ~N lines] chip and a probe
key echoes. Sizes: 20/40/100/500 lines, ~80 chars/line."""
import fcntl, json, os, pty, select, struct, subprocess, sys
import tempfile, termios, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
failures = []

def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label
          + ((" :: " + str(detail)) if detail and not cond else ""))
    if not cond:
        failures.append(label)
    sys.stdout.flush()

def run_case(lines, width_chars=80, bracketed=True, budget=20.0,
             body_override=None, expect=None):
    home = tempfile.mkdtemp(prefix="paste-home-")
    proj = tempfile.mkdtemp(prefix="paste-proj-")
    cfgdir = os.path.join(home, ".config", "opencode")
    os.makedirs(cfgdir)
    with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
        json.dump({"permission": {"shell": "allow", "bash": "allow"}}, f)
    subprocess.run(["git", "init", "-q", proj], check=False)
    env = dict(os.environ, HOME=home, TERM="xterm-256color",
               OPENCODE_CONFIG_DIR=cfgdir,
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
    proc = subprocess.Popen([MAIN], cwd=proj, env=env, stdin=slave,
                            stdout=slave, stderr=slave, close_fds=True)
    os.close(slave)
    screen = b""
    def pump_until(pred, timeout):
        nonlocal screen
        end = time.time() + timeout
        while time.time() < end:
            if pred(screen):
                return True
            r, _, _ = select.select([master], [], [], 0.1)
            if r:
                try:
                    chunk = os.read(master, 65536)
                except OSError:
                    break
                if not chunk:
                    break
                screen += chunk
        return pred(screen)
    try:
        pump_until(lambda s: len(s) > 200, 15)
        time.sleep(1.0)
        pump_until(lambda s: False, 0.5)
        body = body_override if body_override is not None else "\n".join(
            ("line %04d " % i) + "x" * max(0, width_chars - 10)
            for i in range(lines))
        payload = body.encode()
        if bracketed:
            payload = b"\x1b[200~" + payload + b"\x1b[201~"
        mark = len(screen)
        t0 = time.time()
        os.write(master, payload)
        chip = expect.encode() if expect else ("[Pasted ~%d lines]" % lines).encode()
        ok = pump_until(lambda s: chip in s[mark:], budget)
        dt = time.time() - t0
        out_bytes = len(screen) - mark
        # probe key responsiveness after paste
        mark2 = len(screen)
        t1 = time.time()
        os.write(master, b"Z")
        ok2 = pump_until(lambda s: b"Z" in s[mark2:], 10)
        dt2 = time.time() - t1
        print("lines=%d bytes=%d bracketed=%s chip=%s %.2fs out=%dB probe=%s %.2fs"
              % (lines, len(body), bracketed, ok, dt, out_bytes, ok2, dt2))
        return ok, dt, ok2, dt2
    finally:
        try:
            proc.kill()
        except Exception:
            pass

def main():
    for lines in [20, 40, 100, 500]:
        ok, dt, ok2, dt2 = run_case(lines)
        check("paste %d lines chip <5s" % lines, ok and dt < 5, "%.2fs" % dt)
        check("paste %d lines probe <2s" % lines, ok2 and dt2 < 2, "%.2fs" % dt2)
    # content integrity: CRLF paste folds, CJK paste folds,
    # small two-line paste lands as text
    crlf = "\r\n".join("crlf line %d abcdefghij" % i for i in range(30))
    ok, dt, _, _ = run_case(30, body_override=crlf)
    check("CRLF 30 lines chip", ok and dt < 5, "%.2fs" % dt)
    cjk = "\n".join("中文粘贴第%d行内容测试abc" % i for i in range(30))
    ok, dt, _, _ = run_case(30, body_override=cjk)
    check("CJK 30 lines chip", ok and dt < 5, "%.2fs" % dt)
    ok, dt, _, _ = run_case(2, body_override="hello paste\nsecond line",
                            expect="second line")
    check("small paste text lands", ok, "%.2fs" % dt)
    # unbracketed paste (terminal without ?2004): raw key flood
    # must coalesce to the same folded chip, no per-line submit
    # (user 2026-12-30 black screen 3min; 500x80 was 77s)
    for lines in [40, 500]:
        ok, dt, ok2, dt2 = run_case(lines, bracketed=False)
        check("unbracketed %d lines chip <5s" % lines,
              ok and dt < 5, "%.2fs" % dt)
        check("unbracketed %d lines probe <2s" % lines,
              ok2 and dt2 < 2, "%.2fs" % dt2)
    print("FAILURES", failures)
    sys.exit(1 if failures else 0)

if __name__ == "__main__":
    main()
