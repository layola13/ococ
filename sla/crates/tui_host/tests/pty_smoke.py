#!/usr/bin/env python3
"""PTY smoke: original vs assembled TUI, 1:1 transcript compare.

Design (xiaomao 84004): drive both binaries under a real pty with
the same winsize, env, cwd fixture and scripted key bytes; compare
escaped transcripts byte-for-byte after the same normalization the
face128 runtty leg uses (placeholder text). Any other diff is a
failure, printed as first differing offset with context.

Baseline capture (before the assembled entry exists):
  pty_smoke.py --capture-orig PREFIX --orig "CMD..."
    writes PREFIX.orig (normalized transcript) + PREFIX.meta.json
    (argv/winsize/keys/env/rc/sha256 provenance); refuses to
    overwrite an existing baseline unless --force.
  pty_smoke.py --compare-prefix PREFIX --new "CMD..."
    replays the recorded winsize/keys/home against the new binary
    and compares with PREFIX.orig; writes PREFIX.new.
Direct compare:
  pty_smoke.py --orig "CMD..." --new "CMD..." [--keys HEX]
Commands are argv lists; each runs in its own pty with the winsize
set on the slave before fork (no ioctl-after-exec race), a mid-run
resize (+20 cols, SIGWINCH path) once the wait marker appears,
then the scripted keys. Exit 0 = identical, 1 = diff/timeout.
"""
import argparse, fcntl, hashlib, json, os, re, select, shlex, signal
import struct, sys, termios, time

def run_pty(argv, keys, cols, rows, env_extra, wait_for, keys_delay_ms,
            timeout=30):
    master, slave = os.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ,
                struct.pack("HHHH", rows, cols, 0, 0))
    pid = os.fork()
    if pid == 0:
        try:
            os.close(master)
            os.setsid()
            fcntl.ioctl(slave, termios.TIOCSCTTY, 0)
            os.dup2(slave, 0)
            os.dup2(slave, 1)
            os.dup2(slave, 2)
            if slave > 2:
                os.close(slave)
            os.environ.update(env_extra)
            os.execvp(argv[0], argv)
        except BaseException:
            os._exit(127)
    os.close(slave)
    out, sent, status = b"", False, None
    deadline = time.time() + timeout
    while time.time() < deadline:
        r, _, _ = select.select([master], [], [], 0.5)
        if master in r:
            try:
                chunk = os.read(master, 65536)
            except OSError:
                chunk = b""
            if chunk:
                out += chunk
                if not sent and wait_for in out:
                    if keys_delay_ms:
                        time.sleep(keys_delay_ms / 1000.0)
                    # resize mid-run: SIGWINCH path, then keys
                    fcntl.ioctl(master, termios.TIOCSWINSZ,
                                struct.pack("HHHH", rows, cols + 20, 0, 0))
                    if keys:
                        os.write(master, keys)
                    sent = True
        wpid, st = os.waitpid(pid, os.WNOHANG)
        if wpid == pid:
            status = st
            while True:
                r, _, _ = select.select([master], [], [], 0.2)
                if master not in r:
                    break
                try:
                    chunk = os.read(master, 65536)
                except OSError:
                    chunk = b""
                if not chunk:
                    break
                out += chunk
            break
    os.close(master)
    if status is None:
        try:
            os.killpg(pid, signal.SIGKILL)
        except OSError:
            os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
        return None, out
    return os.waitstatus_to_exitcode(status), out

def normalize(out):
    # face128 runtty normalization: random placeholder text only.
    return re.sub(rb'Ask anything\xe2\x80\xa6 "[^"]*"',
                  b'Ask anything\xe2\x80\xa6 "X"', out)

def esc(b):
    return "".join(chr(c) if 32 <= c < 127 and c not in (92, 124)
                   else "\\x%02x" % c for c in b)

def diff_report(no, nn):
    for i in range(min(len(no), len(nn))):
        if no[i] != nn[i]:
            print(f"first diff at {i}: orig={esc(no[max(0,i-40):i+40])}")
            print(f"                 new ={esc(nn[max(0,i-40):i+40])}")
            return
    print("length diff only; tail orig=" + esc(no[-80:]))
    print("                  tail new =" + esc(nn[-80:]))

def meta_for(argv, cols, rows, keys, env, rc, raw, norm):
    return {
        "argv": argv, "cols": cols, "rows": rows,
        "resize_cols": cols + 20, "keys_hex": keys.hex(),
        "env": env, "rc": rc,
        "raw_bytes": len(raw), "normalized_bytes": len(norm),
        "raw_sha256": hashlib.sha256(raw).hexdigest(),
        "normalized_sha256": hashlib.sha256(norm).hexdigest(),
        "normalization": "placeholder text only (face128 runtty)",
        "captured_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
    }

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--orig", help="shell-quoted argv")
    ap.add_argument("--new", help="shell-quoted argv")
    ap.add_argument("--self-test", action="store_true",
                    help="run the built-in fixture on both sides")
    ap.add_argument("--keys", default=None,
                    help="hex keys; overrides --script")
    ap.add_argument("--script", default="basic",
                    choices=("basic", "paste", "mouse", "kitty", "leader", "edit", "history", "autocomplete", "dialog", "theme", "sidebar", "visual", "loop", "entry", "main", "root", "envhooks", "workspace", "parent", "helpver", "modelsstats", "serveupgrade", "uninstallapi", "removalhttp", "authsession", "parents", "credential", "http", "store", "toolns", "fileaccess", "providererror", "goal", "decision", "managedpolicy", "usagekv", "fsutil", "mimeshell", "unigitfm", "logwatch", "pxcache", "fuzzydbg", "evmp", "loccmd", "fmtfs", "oauthpkg", "livecfg", "provcfg", "cfgauth", "discws", "refcache", "ximgturn", "toolreq", "driveloop", "keyedit", "histwire", "fuzzywire", "argvwire", "optwire", "visualrow", "settlewire", "paintwire", "capsreply", "themewire", "mousewire", "selwire", "scrollwire", "toastwire", "manualwire", "multiclickwire", "themediscwire", "builtinwire", "v2wire", "widewire", "graphewire", "editwire", "undowire", "legacywire", "altwire", "ctrlshiftwire", "acmovewire", "visualwire", "fnkeywire", "x10wire", "urxvt", "altctrlwire", "keypadwire", "shiftabwire", "ctrltabwire", "alttabwire", "unreadwire", "tabselectwire", "reopenwire", "tabhistwire", "leaderwire", "variantwire", "modelcyclewire", "scrollkeywire", "homeendwire", "palettewire", "openmenuwire", "bgwire", "pastewire", "dialognavwire", "dialogfilterwire", "dialoggrapheme", "dialogfuzzywire", "dialogaccentwire", "dialoggroupwire", "dialogfieldwire", "dialogstatewire", "dialogskipwire", "dialogorderwire", "dialogthresholdwire", "dialogmodelwire", "dialogkindwire", "dialogfooterwire", "dialogmodelorderwire", "dialogpalettewire", "dialogpluginwire", "dialogthemewire", "dialogvariantwire", "dialogmcpwire", "dialogskillwire", "dialogusagewire"),
                    help="named key script for orig capture/compare: "
                         "basic=hi CR !ls ESC Ctrl-C, paste=bracketed "
                         "paste with newline, mouse=SGR press/drag/"
                         "release/wheel/hover, kitty=CSI-u ctrl-a/"
                         "shift-enter/release")
    ap.add_argument("--cols", type=int, default=80)
    ap.add_argument("--rows", type=int, default=24)
    ap.add_argument("--home", default="/tmp/tui_home")
    ap.add_argument("--wait-for", default="\x1b[?1049h",
                    help="marker bytes (utf-8) before resize+keys")
    ap.add_argument("--keys-delay-ms", type=int, default=0)
    ap.add_argument("--save-prefix",
                    help="write normalized transcripts to PREFIX.orig/.new")
    ap.add_argument("--capture-orig", metavar="PREFIX",
                    help="capture original baseline only: PREFIX.orig "
                         "+ PREFIX.meta.json")
    ap.add_argument("--compare-prefix", metavar="PREFIX",
                    help="run --new with recorded baseline parameters "
                         "and compare against PREFIX.orig")
    ap.add_argument("--force", action="store_true",
                    help="allow overwriting a captured baseline")
    a = ap.parse_args()
    if a.self_test:
        fixture = (sys.executable + " -c \"import os,sys,tty;tty.setraw(0);"
                   "sys.stdout.write(chr(27)+'[?1049hAsk anything\\u2026 "
                   "\\\"fixture\\\"');sys.stdout.flush();"
                   "os.read(0,64);sys.stdout.write(chr(27)+'[?1049l');"
                   "sys.stdout.flush()\"")
        a.orig = a.new = fixture
    env = {"HOME": a.home, "COLUMNS": str(a.cols), "LINES": str(a.rows)}
    scripts = {
        "basic": b"hi\r!ls\x1b\x03",
        "paste": b"\x1b[200~hello\nworld\x1b[201~\x03",
        "mouse": (b"\x1b[<0;10;5M\x1b[<32;11;5M\x1b[<0;11;5m"
                  b"\x1b[<64;11;5M\x1b[<35;12;6M\x03"),
        "kitty": b"\x1b[97;5u\x1b[13;2u\x1b[1;5:3A\x03",
        "leader": b"\x18\x1b\x10\x1b\x03",
        "edit": b"hello world\x01\x05\x1bb\x17\x03",
        "history": b"first\rsecond\r\x1b[A\x1b[A\x1b[B\x03",
        "autocomplete": b"/mo\t\x1b@bu\t\x1b[B\x1b\x03",
        "dialog": b"\x10mo\x1b[B\x1b[A\x7f\x1b\x03",
        "theme": b"\x10theme\r\x1b[B\r\x03",
        "sidebar": b"\x18b\x1b\x03",
        "visual": b"the quick brown fox jumps over\x1b[1;2A\x1b[1;2B\x01\x05\x03",
        "loop": b"hello\r/clear\r\x10\x1b\x03",
        "entry": b"hello\r\x1b\x1b\x03",
        "main": b"hello\r/clear\r\x10\x1b\x03",
        "root": b"/goal status\rhello\r\x03",
        "envhooks": b"!ls\r/compact\r\x10\x1b\x03",
        "workspace": b"\x18w\x1b[B\r\x1b\x03",
        "parent": b"\x10auth\r\x1b\x03",
        "helpver": b"--help\r--version\r\x03",
        "modelsstats": b"models --help\rstats --help\r\x03",
        "serveupgrade": b"serve --help\rupgrade --help\r\x03",
        "uninstallapi": b"uninstall --help\rapi --help\rreload --help\rpair --help\r\x03",
        "removalhttp": b"uninstall --dry-run\rapi get /api/info\rpair\r\x03",
        "authsession": b"auth list\rsession list\rauth --help\rsession --help\r\x03",
        "parents": b"service status\rmcp list\rplugin list\rdebug paths\rmachine list\r\x03",
        "credential": b"auth list\rauth export\rauth --help\r\x03",
        "http": b"models\rstats\rserve --help\r\x03",
        "store": b"session list\rsession list --help\r\x03",
        "toolns": b"models\rstats\r\x03",
        "fileaccess": b"@src/main.ml\r@~/docs\r\x03",
        "providererror": b"models\rstats\r\x03",
        "goal": b"/goal ship it\r/goal pause\r\x03",
        "decision": b"decide\r\x03",
        "managedpolicy": b"auth list\r\x03",
        "usagekv": b"stats\r\x03",
        "fsutil": b"ls\r\x03",
        "mimeshell": b"pwd\r\x03",
        "unigitfm": b"git --version\r\x03",
        "logwatch": b"tail -f opencode.log\r\x03",
        "pxcache": b"ls ~/.cache/opencode\r\x03",
        "fuzzydbg": b"grep -r fuzzy lib\r\x03",
        "evmp": b"grep -r event lib\r\x03",
        "loccmd": b"grep -r location lib\r\x03",
        "fmtfs": b"grep -r formatter lib\r\x03",
        "oauthpkg": b"grep -r oauth lib\r\x03",
        "livecfg": b"grep -r live_overlay lib\r\x03",
        "provcfg": b"grep -r provider_options lib\r\x03",
        "cfgauth": b"grep -r config_wire lib\r\x03",
        "discws": b"grep -r config_discovery lib\r\x03",
        "refcache": b"grep -r reference lib\r\x03",
        "ximgturn": b"grep -r x25519 lib\r\x03",
        "toolreq": b"grep -r ai_tool_stream lib\r\x03",
        "driveloop": b"hi\r\x03",
        "keyedit": b"hello\x1b[D\x1b[DZ\r\x03",
        "histwire": b"first\rsecond\r\x1b[A\x1b[A\x1b[B/mo\t\x1b@bu\t\x03",
        "fuzzywire": b"/mo\t\x1b@bu\t\x03@\x1b/he\r",
        "argvwire": b"argv\r\x03",
        "optwire": b"/qu\t\x1b@\x1b/mo\t\x03",
        "visualrow": b"hello world this wraps around the terminal width for sure\x1b[A\x1b[B\x03",
        "settlewire": b"hi\r\x1bsecond\r\x03",
        "paintwire": b"hello\x1b[D\x1b[IZ\r\x1b[O\x1b[Isecond\r\x03",
        "capsreply": (b"\x1b[?1016;1$y\x1b[?2027;1$y\x1b[?2031;1$y"
                      b"\x1b[?1004;1$y\x1b[?2004;1$y\x1b[?2026;1$y"
                      b"\x1bP1+r524742=1\x1b\\\x1bP>|kitty 0.36\x1b\\"
                      b"\x1b[?3u\x1b_Gi=31;OK\x1b\\\x1b[?997;1n"
                      b"\x1b[?62;22chello\x03"),
        "themewire": (b"\x1b[?997;2nhello\x1b[?997;1n"
                      b"\x03"),
        "mousewire": (b"\x1b[<35;12;6M\x1b[<0;10;5M"
                      b"\x1b[<32;11;5M\x1b[<0;11;5m"
                      b"\x1b[<65;10;5M\x1b[<64;10;5M"
                      b"\x03"),
        "selwire": (b"\x1b[<0;1;1M\x1b[<32;9;1M"
                    b"\x1b[<0;9;1m\x1b[<0;1;2M"
                    b"\x1b[<32;20;6M\x1b[<0;20;6m"
                    b"\x03"),
        "scrollwire": (b"\x1b[<65;10;3M\x1b[<65;10;3M"
                       b"\x1b[<64;10;3M\x1b[<67;10;3M"
                       b"\x1b[<66;10;3M\x03"),
        "toastwire": (b"\x1b[<0;1;1M\x1b[<32;9;1M"
                      b"\x1b[<0;9;1m\x1b[<35;50;2M"
                      b"\x1b[<35;2;6M\x1b[<0;50;2M"
                      b"\x1b[<0;50;2m\x03"),
        "manualwire": (b"\x1b[<0;1;1M\x1b[<32;9;1M"
                       b"\x1b[<0;9;1m\x1b[<2;5;1M"
                       b"\x03\x1b\x03"),
        "multiclickwire": (b"hello world"
                           b"\x1b[<0;3;24M\x1b[<0;3;24m"
                           b"\x1b[<0;3;24M\x1b[<0;3;24m"
                           b"\x1b[<0;3;24M\x1b[<0;3;24m"
                           b"\x03"),
        "themediscwire": (b"hello world"
                          b"\x1b[<0;1;1M\x1b[<32;9;1M"
                          b"\x1b[<0;9;1m\x03"),
        "builtinwire": (b"hello world"
                        b"\x1b[<0;1;1M\x1b[<32;9;1M"
                        b"\x1b[<0;9;1m\x03"),
        "v2wire": (b"hello world"
                   b"\x1b[<0;1;1M\x1b[<32;9;1M"
                   b"\x1b[<0;9;1m\x03"),
        "widewire": ("\u4f60\u597d\u4e16\u754c"
                     " hello".encode()
                     + b"\x1b[<0;3;6M\x1b[<32;10;6M"
                     + b"\x1b[<0;10;6m\x03"),
        "graphewire": (
            ("\U0001F468\u200d\U0001F469\u200d"
             "\U0001F467\U0001F1E8\U0001F1F3"
             "1\ufe0f\u20e3 hello").encode()
            + b"\x1b[<0;3;24M\x1b[<32;9;24M"
            + b"\x1b[<0;9;24m\x03"),
        "editwire": (
            ("\U0001F468\u200d\U0001F469\u200d"
             "\U0001F467\U0001F1E8\U0001F1F3"
             "e\u0301 hello").encode()
            + b"\x1b[1D\x1b[1D\x7f\x1b[1;2D\x7f"
            + b"\x1b[1H\x1b[57349u\x03"),
        "undowire": (
            b"hello world\x1b[45;5u\x1b[45;5u"
            b"\x1b[46;5u\x1b[1H\x04\x04"
            b"\x1b[45;5u\x1b[46;5u\x03"),
        "legacywire": (
            b"hello world\x1b[D\x1b[D\x1b[C"
            b"\x1b[H\x1b[3~\x1b[F\x1b[3;5~"
            b"\x1bOD\x1bOC\x1b[Z\x1b[200~"
            b"\x1b[D\x1b[201~\x03"),
        "altwire": (
            b"hello world\x1bb\x1bf\x1ba\x1bd"
            b"\x1be\x1bB\x1b\x7f\x1b\x1b"
            b"\x1b[200~\x1bb\x1b[201~\x03"),
        "ctrlshiftwire": (
            b"hello world\x1b[97;6uX"
            b"\x1b[45;5u\x1b[101;6uY"
            b"\x1b[100;6u\x1b[45;5u"
            b"\x1b[107;6u\x03"),
        "acmovewire": (
            b"/\x0e\x0e\x10\x1b[110;5u"
            b"\x1b[112;6u\x1b[78;6u\x03"),
        "visualwire": (
            b"aaaa bbbb cccc dddd eeee ffff"
            b"\x1ba\x1be\x1bA\x1b[1;2A"
            b"\x1b[1;2B\x1b[101;4u\x03"),
        "fnkeywire": (
            b"hello\x1b[25~\x1b[[A\x1bOp\x1bOq"
            b"\x1bOc\x1b[26;5~\x1b[[E\x03"),
        "x10wire": (
            b"hello\x1b[M *%\x1b[M#*%"
            b"\x1b[Ma,%\x1b[MC,&\x03"),
        "urxvt": (
            b"hello\x1b[32;10;5M\x1b[35;10;5M"
            b"\x1b[97;12;6M\x1b[67;12;6M\x03"),
        "altctrlwire": (
            b"hello world\x1b\x08\x1b\rX\x1b\t"
            b"\x1b\x01Y\x05\x03"),
        "keypadwire": (
            b"1\x1bOk2\x1bOm3\x1bOX4\x1bOM\x03"),
        "shiftabwire": (
            b"/\x1b[Z\t\x1b[Zhi\x1b[Z\x03"),
        "ctrltabwire": (
            b"/\x1b[9;5u\t\x1b[9;6uhi\x1b[9;5u\x03"),
        "alttabwire": (
            b"/\x1b[1;3B\t\x1b[1;3Ahi\x1b[1;3B\x03"),
        "unreadwire": (
            b"/\x1b[1;4B\t\x1b[1;4Ahi\x1b[1;4B\x03"),
        "tabselectwire": (
            b"/\x1b[50;5u\t\x1b[49;5uhi\x1b[50;5u\x03"),
        "reopenwire": (
            b"/\x1b[116;6u\t\x1b[116;6uhi\x1b[116;6u\x03"),
        "tabhistwire": (
            b"/\x1b[105;5u\t\x1b[105;5uhi\x1b[105;5u\x03"),
        "leaderwire": (
            b"/\x18n\t\x182hi\x18w\x03"),
        "variantwire": (
            b"/\x14\t\x14hi\x14\x03"),
        "modelcyclewire": (
            b"/\x1bOQ\t\x1b[1;2Qhi\x1bOQ\x03"),
        "scrollkeywire": (
            b"/\x1b[5~\t\x1b[6~hi\x1b[5~\x03"),
        "homeendwire": (
            b"/\x1b[H\t\x1b[Fhi\x1b[1;3F\x03"),
        "palettewire": (
            b"/\x10\t\x10hi\x0e\x1b[A\x03"),
        "openmenuwire": (
            b"/\x0f\t\x0fhi\x0e\x1b[A\x03"),
        "bgwire": (
            b"/\x02\t\x02hi\x02\x1b[A\x03"),
        "pastewire": (
            b"/\x16\t\x16hi\x16\x1b[A\x03"),
        "dialognavwire": (
            b"/\x1b[6~\t\x1b[5~hi\x1b[H\x1b[F\x03"),
        "dialogfilterwire": (
            b"/ta\x7f\t\x10ta\x03hi\x7f\x03"),
        "dialoggrapheme": (
            b"/e\xcc\x81\x7f\t\x10ta\x03hi\x7f\x03"),
        "dialogfuzzywire": (
            b"/alp\x7f\t\x10alp\x03hi\x7f\x03"),
        "dialogaccentwire": (
            b"/caf\xc3\xa9\x7f\t\x10cafe\x03hi\x7f\x03"),
        "dialoggroupwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogfieldwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogstatewire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogskipwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogorderwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogthresholdwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogmodelwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogkindwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogfooterwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogmodelorderwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogpalettewire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogpluginwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogthemewire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogvariantwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogmcpwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogskillwire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
        "dialogusagewire": (
            b"/ses\x7f\t\x10ses\x03hi\x7f\x03"),
    }
    keys = bytes.fromhex(a.keys) if a.keys else scripts[a.script]
    wait_for = a.wait_for.encode()
    if a.capture_orig:
        if not a.orig:
            ap.error("--capture-orig requires --orig")
        for suffix in (".orig", ".meta.json"):
            if os.path.exists(a.capture_orig + suffix) and not a.force:
                print(f"REFUSE overwrite {a.capture_orig + suffix} "
                      "(--force to replace baseline)")
                return 1
        rc, out = run_pty(shlex.split(a.orig), keys, a.cols, a.rows,
                          env, wait_for, a.keys_delay_ms)
        if rc is None:
            print("TIMEOUT capturing orig baseline")
            return 1
        norm = normalize(out)
        with open(a.capture_orig + ".orig", "wb") as f:
            f.write(norm)
        meta = meta_for(shlex.split(a.orig), a.cols, a.rows, keys,
                        env, rc, out, norm)
        with open(a.capture_orig + ".meta.json", "w") as f:
            json.dump(meta, f, indent=2, sort_keys=True)
            f.write("\n")
        print(f"captured orig rc={rc} bytes={len(norm)} "
              f"sha256={meta['normalized_sha256']}")
        return 0
    if a.compare_prefix:
        if not a.new:
            ap.error("--compare-prefix requires --new")
        with open(a.compare_prefix + ".orig", "rb") as f:
            no = f.read()
        with open(a.compare_prefix + ".meta.json") as f:
            meta = json.load(f)
        # Replay recorded parameters exactly; CLI winsize/keys
        # only apply to direct compare and capture.
        cols, rows = meta["cols"], meta["rows"]
        keys = bytes.fromhex(meta["keys_hex"])
        env = meta["env"]
        rc_n, out_n = run_pty(shlex.split(a.new), keys, cols, rows,
                              env, wait_for, a.keys_delay_ms)
        if rc_n is None:
            print("TIMEOUT new vs captured baseline")
            return 1
        nn = normalize(out_n)
        with open(a.compare_prefix + ".new", "wb") as f:
            f.write(nn)
        print(f"orig rc={meta['rc']} bytes={len(no)} "
              f"new rc={rc_n} bytes={len(nn)}")
        if meta["rc"] == rc_n and no == nn:
            print("PTY SMOKE 1:1 OK (captured baseline)")
            return 0
        diff_report(no, nn)
        return 1
    if not a.orig or not a.new:
        ap.error("--orig and --new required (or --self-test / "
                 "--capture-orig / --compare-prefix)")
    rc_o, out_o = run_pty(shlex.split(a.orig), keys, a.cols, a.rows,
                          env, wait_for, a.keys_delay_ms)
    rc_n, out_n = run_pty(shlex.split(a.new), keys, a.cols, a.rows,
                          env, wait_for, a.keys_delay_ms)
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
    diff_report(no, nn)
    return 1

if __name__ == "__main__":
    sys.exit(main())
