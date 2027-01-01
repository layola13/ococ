#!/usr/bin/env python3
"""cxu-logo words + badge check (user 2027-01-01): multi-word DIY
logo (space/- separated, gap + alternating shade), custom red
script badge (base on opencode) at last/middle/first/bottom.
Real TUI in pty, 120x40, cli.json seeded per case; plain-text
screen captures saved under ~/workspace/cxu-logo-shots/."""
import fcntl, json, os, pty, re, select, struct, subprocess
import sys, tempfile, termios, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
SHOTS = os.path.expanduser("~/workspace/cxu-logo-shots")
os.makedirs(SHOTS, exist_ok=True)
failures = []

def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label +
          ((" :: " + str(detail)) if detail and not cond else ""))
    if not cond:
        failures.append(label)
    sys.stdout.flush()

def run_case(name, cli):
    home = tempfile.mkdtemp(prefix="cxulogo-home-")
    proj = tempfile.mkdtemp(prefix="cxulogo-proj-")
    cfgdir = os.path.join(home, ".config", "opencode")
    os.makedirs(cfgdir)
    with open(os.path.join(cfgdir, "cli.json"), "w") as f:
        json.dump(cli, f)
    env = dict(os.environ, HOME=home, TERM="xterm-256color",
               OPENCODE_CONFIG_DIR=cfgdir,
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
    proc = subprocess.Popen([MAIN], cwd=proj, env=env,
                            stdin=slave, stdout=slave, stderr=slave)
    os.close(slave)
    screen = b""
    end = time.time() + 25
    while time.time() < end:
        r, _, _ = select.select([master], [], [], 0.3)
        if r:
            try:
                chunk = os.read(master, 65536)
            except OSError:
                break
            if not chunk:
                break
            screen += chunk
            if "Ask anything" in screen.decode("utf-8", "replace"):
                # let the logo frame settle
                time.sleep(0.6)
                r, _, _ = select.select([master], [], [], 0.5)
                if r:
                    try:
                        screen += os.read(master, 65536)
                    except OSError:
                        pass
                break
    try:
        os.write(master, b"\x03")
        proc.wait(timeout=5)
    except Exception:
        proc.kill()
    plain = screen.decode("utf-8", "replace")
    plain = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", plain)
    plain = re.sub(r"\x1b\][^\x07]*\x07", "", plain)
    with open(os.path.join(SHOTS, name + ".txt"), "w") as f:
        f.write(plain)
    return plain

badge = "𝓫𝓪𝓼𝓮 𝓸𝓷 𝓸𝓹𝓮𝓷𝓬𝓸𝓭𝓮"
for pos in ["last", "middle", "first", "bottom"]:
    plain = run_case("codex-ultra-" + pos, {
        "logo": "custom", "logo_text": "CODEX-ULTRA",
        "logo_badge": "base on opencode", "logo_badge_pos": pos})
    check(pos + " badge", badge in plain)
    check(pos + " logo glyphs", "█" in plain)
plain = run_case("open-ultra", {
    "logo": "custom", "logo_text": "OPEN ULTRA"})
check("open ultra badge fast", "𝓯𝓪𝓼𝓽" in plain)
check("open ultra glyphs", "█" in plain)
plain = run_case("single-mycode", {
    "logo": "custom", "logo_text": "MYCODE", "logo_badge": ""})
check("single badge hidden", "𝓯" not in plain)
print("FAILURES", failures)
sys.exit(1 if failures else 0)
