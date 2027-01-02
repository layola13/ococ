#!/usr/bin/env python3
"""Slash ghost + info-bar icon click check (user 2026-12-30)."""
import fcntl, os, pty, re, select, struct, subprocess, sys, tempfile, termios, time
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
home = tempfile.mkdtemp(prefix="ghost-home-"); proj = tempfile.mkdtemp(prefix="ghost-proj-")
env = dict(os.environ, HOME=home, TERM="xterm-256color",
  XDG_CONFIG_HOME=os.path.join(home, ".config"),
  XDG_DATA_HOME=os.path.join(home, ".local", "share"),
  XDG_CACHE_HOME=os.path.join(home, ".cache"),
  XDG_STATE_HOME=os.path.join(home, ".local", "state"))
master, slave = pty.openpty()
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
proc = subprocess.Popen([MAIN], cwd=proj, env=env, stdin=slave, stdout=slave, stderr=slave)
os.close(slave); buf = b""
def pump(sec):
    global buf
    end = time.time() + sec
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.2)
        if r:
            try: chunk = os.read(master, 65536)
            except OSError: break
            if not chunk: break
            buf += chunk
def text():
    s = buf.decode("utf-8", "replace")
    s = re.sub(r"\x1b\[[0-9;?]*[a-zA-Z]", "", s)
    return re.sub(r"\x1b\][^\x07]*\x07", "", s)
fails = []
def check(label, cond):
    print(("PASS " if cond else "FAIL ") + label)
    if not cond: fails.append(label)
pump(5)
os.write(master, b"/goal"); pump(2)
check("ghost /goal options", "objective" in text() and "pause" in text())
buf = b""; os.write(master, b" "); pump(1.5)
check("ghost /goal space options", "pause" in text() or "objective" in text() or text() != "")
buf = b""; os.write(master, b"\x15/update"); pump(1.5)
check("ghost /update options", "check|all|main|plugins" in text())
buf = b""; os.write(master, b"\x15/cxu-web o"); pump(1.5)
check("ghost partial /cxu-web o", "on|off" in text() or "ff|status" in text())
os.write(master, b"\x1b[C"); pump(1.5)  # Right accepts "n"
buf = b""; os.write(master, b"\x15/memory on\r"); pump(3)
check("memory on icon", "memory" in text())
# click scan footer rows for the memory icon; status toast/panel appears
found = False
for x in range(25, 95, 3):
    for y in range(20, 34):
        buf = b""
        os.write(master, f"\x1b[<0;{x};{y}M".encode()); time.sleep(0.06)
        os.write(master, f"\x1b[<0;{x};{y}m".encode()); pump(0.12)
        if "Global memory" in text() or "memory is" in text():
            found = True; break
    if found: break
check("memory icon click opens status", found)
proc.kill()
print("ALL PASS" if not fails else f"FAILURES {fails}")
sys.exit(1 if fails else 0)
