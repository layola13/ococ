#!/usr/bin/env python3
"""PTY smoke: original vs assembled TUI, 1:1 transcript compare.

Design (xiaomao 84004): drive both binaries under a real pty with
the same winsize, env, cwd fixture and scripted key bytes; compare
escaped transcripts byte-for-byte after the same normalization the
face128 runtty leg uses (placeholder text). Any other diff is a
failure, printed as first differing offset with context.

Usage:
  pty_smoke.py --orig "CMD..." --new "CMD..." [--keys HEX] [--cols N --rows N]
Commands are argv lists separated by -- ; each runs in its own pty.
Exit 0 = transcripts identical after normalization, 1 = diff/timeout.
"""
import argparse, fcntl, os, pty, re, select, shlex, struct, sys, termios, time

def run_pty(argv, keys, cols, rows, env_extra, timeout=30):
    pid, fd = pty.fork()
    if pid == 0:
        os.environ.update(env_extra)
        os.execvp(argv[0], argv)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    out, sent, status = b"", False, None
    deadline = time.time() + timeout
    while time.time() < deadline:
        r, _, _ = select.select([fd], [], [], 0.5)
        if fd in r:
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                chunk = b""
            if chunk:
                out += chunk
                if not sent and b"[?1049h" in out:
                    # resize mid-run: SIGWINCH path, then keys
                    fcntl.ioctl(fd, termios.TIOCSWINSZ,
                                struct.pack("HHHH", rows, cols + 20, 0, 0))
                    os.write(fd, keys)
                    sent = True
        wpid, st = os.waitpid(pid, os.WNOHANG)
        if wpid == pid:
            status = st
            while True:
                r, _, _ = select.select([fd], [], [], 0.2)
                if fd not in r:
                    break
                try:
                    chunk = os.read(fd, 65536)
                except OSError:
                    chunk = b""
                if not chunk:
                    break
                out += chunk
            break
    if status is None:
        os.kill(pid, 9)
        return None, out
    return os.waitstatus_to_exitcode(status), out

def normalize(out):
    # face128 runtty normalization: random placeholder text only.
    return re.sub(rb'Ask anything\xe2\x80\xa6 "[^"]*"',
                  b'Ask anything\xe2\x80\xa6 "X"', out)

def esc(b):
    return "".join(chr(c) if 32 <= c < 127 and c not in (92, 124)
                   else "\\x%02x" % c for c in b)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--orig", help="shell-quoted argv")
    ap.add_argument("--new", help="shell-quoted argv")
    ap.add_argument("--self-test", action="store_true",
                    help="run the built-in fixture on both sides")
    ap.add_argument("--keys", default="68690d216c731b03")  # hi\r!ls ESC Ctrl-C
    ap.add_argument("--cols", type=int, default=80)
    ap.add_argument("--rows", type=int, default=24)
    ap.add_argument("--home", default="/tmp/tui_home")
    ap.add_argument("--save-prefix",
                    help="write normalized transcripts to PREFIX.orig/.new "
                         "(capture the original baseline before the "
                         "assembled entry exists; compare later)")
    a = ap.parse_args()
    if a.self_test:
        fixture = (sys.executable + " -c \"import os,sys,tty;tty.setraw(0);"
                   "sys.stdout.write(chr(27)+'[?1049hAsk anything\\u2026 "
                   "\\\"fixture\\\"');sys.stdout.flush();"
                   "os.read(0,64);sys.stdout.write(chr(27)+'[?1049l');"
                   "sys.stdout.flush()\"")
        a.orig = a.new = fixture
    if not a.orig or not a.new:
        ap.error("--orig and --new required (or --self-test)")
    env = {"HOME": a.home, "COLUMNS": str(a.cols), "LINES": str(a.rows)}
    keys = bytes.fromhex(a.keys)
    rc_o, out_o = run_pty(shlex.split(a.orig), keys, a.cols, a.rows, env)
    rc_n, out_n = run_pty(shlex.split(a.new), keys, a.cols, a.rows, env)
    if rc_o is None or rc_n is None:
        print(f"TIMEOUT orig_rc={rc_o} new_rc={rc_n}")
        return 1
    no, nn = normalize(out_o), normalize(out_n)
    if a.save_prefix:
        with open(a.save_prefix + ".orig", "wb") as f:
            f.write(no)
        with open(a.save_prefix + ".new", "wb") as f:
            f.write(nn)
    print(f"orig rc={rc_o} bytes={len(no)} new rc={rc_n} bytes={len(nn)}")
    if rc_o == rc_n and no == nn:
        print("PTY SMOKE 1:1 OK")
        return 0
    for i in range(min(len(no), len(nn))):
        if no[i] != nn[i]:
            print(f"first diff at {i}: orig={esc(no[max(0,i-40):i+40])}")
            print(f"                 new ={esc(nn[max(0,i-40):i+40])}")
            break
    else:
        print("length diff only; tail orig=" + esc(no[-80:]))
        print("                  tail new =" + esc(nn[-80:]))
    return 1

if __name__ == "__main__":
    sys.exit(main())
