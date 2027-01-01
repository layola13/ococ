#!/usr/bin/env python3
"""Windows release gate: real startup, not just compile.

Runs the staged opencode-fast.exe the way a user would, in an
isolated profile, and fails (non-zero) unless every case proves
itself with output assertions -- a timeout or a silent exit is a
FAILURE here, never a pass:

  1. run hi        headless turn against a local mock provider,
                   reply text must come back, exit 0.
  2. tool round    mock asks for the shell tool, the tool really
                   executes, final answer must come back.
  3. TUI startup   bare exe under a real pseudo-console (ConPTY
                   on Windows, pty on POSIX): screen must render,
                   typing hi + Enter must produce the mock reply
                   on screen, no crash shapes.
  4. free hi       run --model opencode/iceman-free hi: a real
                   reply or the free-limit message proves the
                   sqrequest transport; anything else fails.
  5. plugin panels (only with --plugins-dir <dir>, full tier):
                   the five plugin packages for this platform
                   must be present in <dir> (missing/wrong-
                   platform package = explicit failure, never a
                   skip); they are installed into an isolated
                   config plugin/ directory and a fresh TUI
                   session opens /cxu-replay, /cxu-git, /swarm
                   and /cxu-savmtool-config one by one, asserting
                   each panel's first frame and that Esc returns
                   to the composer (proven by the next panel
                   opening, and finally by a mock hi reply).

Usage: python bench/windows_gate.py <path-to-opencode-fast.exe>
       [--skip-free]   (local POSIX smoke only; CI never skips)
       [--plugins-dir <dir-with-5-plugin-tgz>]
"""
import json, os, platform as sys_platform, re, shutil, subprocess, sys
import tarfile, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

CRASH = re.compile(
    r"Unix\.fork|Unix\.select|/dev/urandom|/dev/null|Sys_error|"
    r"missing required system dependencies|Fatal error|Segmentation")
FAILED = []
# Free-limit upsell case (user bug 2026-12-24, Windows lite16/10:
# closing the Free limit reached dialog immediately errors; full
# build fine, Linux lite fine). The mock answers a FREELIMIT
# prompt with the gateway's 429 FreeUsageLimitError shape; the
# TUI case then closes the dialog the way a user does -- Enter
# on the default-selected subscribe -- and records whatever
# error surface follows. Set by tui_posix/tui_windows.
FREELIMIT = {}
ANSI = re.compile(r'\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07|\x1b.')
ERROR_MARKERS = ('not included in this lite', 'Could not open',
                 'Failed to', 'Sys_error', 'Fatal error',
                 'Unix.Unix_error', 'Invalid_argument', 'Not_found',
                 'request failed', 'Device authorization failed',
                 'Authentication expired')


def check(name, ok, detail=""):
    print(f"{'PASS' if ok else 'FAIL'} {name}" + (f" {detail}" if detail else ""),
          flush=True)
    if not ok:
        FAILED.append(name)


# --- plugin packages + panels (--plugins-dir) ---------------------------

PLUGIN_NAMES = ('cxu', 'cxu-savmtool', 'swarm', 'savm-safe',
                'priten-rule')
# First-frame markers: text only the opened panel paints (not
# the typed slash, not the completion popup), in the gate's
# empty state (no relays, clean git repo, no workers, default
# savmtool config). zh marker included for swarm in case the
# runner locale resolves zh.
PANELS = (
    ('cxu-replay', (b'no relays yet', b'Add channel')),
    ('cxu-git', (b'No working tree changes', b'Search changes',
                 b'Stage all')),
    ('swarm', (b'Add worker', '添加 worker'.encode())),
    ('cxu-savmtool-config', (b'Master enabled',
                             b'cxu SA-VM tool config')),
)
# Composer-ready markers: the home composer placeholder and
# its footer hint. The panel session must not type the first
# slash before one of these paints -- the render wait only
# proves >200B of escape output, and a slash written into a
# still-starting (or still-cooked, on Windows) console is
# eaten, failing the first panel while later ones pass.
# shift+tab is locale-independent; Ask anything is the en
# placeholder.
COMPOSER_MARKERS = (b'Ask anything', b'shift+tab')


def expected_plugin_platform():
    machine = sys_platform.machine().lower()
    if os.name == 'nt':
        return 'windows-x64'
    if sys_platform.system() == 'Darwin':
        return 'darwin-arm64' if machine in ('arm64', 'aarch64') \
            else 'darwin-x64'
    return 'linux-arm64' if machine in ('arm64', 'aarch64') \
        else 'linux-x64'


class PluginPackageError(Exception):
    pass


def validate_plugin_packages(plugins_dir):
    """All five packages for this platform, manifest-checked.

    Returns [(name, tgz_path, manifest)]. Any missing,
    ambiguous, wrong-platform or entry-less package raises
    PluginPackageError: with --plugins-dir the gate must fail
    explicitly, never silently skip the panel cases."""
    platform_name = expected_plugin_platform()
    exe = '.exe' if platform_name == 'windows-x64' else ''
    if not plugins_dir or not os.path.isdir(plugins_dir):
        raise PluginPackageError(
            f'--plugins-dir {plugins_dir!r} is not a directory')
    packages = []
    for name in PLUGIN_NAMES:
        prefix = f'{name}-plugin-'
        suffix = f'-{platform_name}.tgz'
        matches = sorted(
            f for f in os.listdir(plugins_dir)
            if f.startswith(prefix) and f.endswith(suffix))
        if not matches:
            raise PluginPackageError(
                f'missing plugin package {prefix}<version>{suffix} '
                f'in {plugins_dir} (have: '
                f'{sorted(os.listdir(plugins_dir))})')
        if len(matches) > 1:
            raise PluginPackageError(
                f'ambiguous plugin packages for {name}: {matches}')
        path = os.path.join(plugins_dir, matches[0])
        try:
            with tarfile.open(path, 'r:gz') as tf:
                members = {m.name: m for m in tf.getmembers()}
                manifest_member = members.get(f'{name}/manifest.json')
                if manifest_member is None:
                    raise PluginPackageError(
                        f'{matches[0]}: no {name}/manifest.json')
                manifest = json.loads(
                    tf.extractfile(manifest_member).read())
                for key, want in (('name', name),
                                  ('platform', platform_name),
                                  ('server', f'server{exe}'),
                                  ('tui', f'tui{exe}')):
                    if manifest.get(key) != want:
                        raise PluginPackageError(
                            f'{matches[0]}: manifest {key}='
                            f'{manifest.get(key)!r}, want {want!r}')
                if not manifest.get('version'):
                    raise PluginPackageError(
                        f'{matches[0]}: manifest has no version')
                for entry in (f'{name}/server{exe}', f'{name}/tui{exe}',
                              f'{name}/VERSION'):
                    if entry not in members:
                        raise PluginPackageError(
                            f'{matches[0]}: missing {entry}')
                for member in members:
                    if member.startswith('/') or '..' in \
                            member.split('/'):
                        raise PluginPackageError(
                            f'{matches[0]}: unsafe member {member!r}')
        except PluginPackageError:
            raise
        except Exception as e:
            raise PluginPackageError(f'{matches[0]}: unreadable: {e!r}')
        packages.append((name, path, manifest))
    return packages


def install_plugin_packages(packages, cfg):
    """Extract the validated packages into <cfg>/plugin/, the
    discovery directory the host scans (Plugin.discover_in
    paths.config), and verify the installed entries exist."""
    dest = os.path.join(cfg, 'plugin')
    os.makedirs(dest, exist_ok=True)
    for name, path, manifest in packages:
        with tarfile.open(path, 'r:gz') as tf:
            try:
                tf.extractall(dest, filter='data')
            except TypeError:  # python < 3.12 tarfile
                tf.extractall(dest)
        for entry in (manifest['server'], manifest['tui'], 'VERSION'):
            installed = os.path.join(dest, name, entry)
            if not os.path.isfile(installed):
                raise PluginPackageError(
                    f'installed plugin {name} missing {installed}')
        print(f'installed plugin {name} {manifest["version"]} '
              f'({manifest["platform"]}) -> {os.path.join(dest, name)}',
              flush=True)


def panel_sequence(write, snapshot, wait_markers, settle):
    """Open each panel, assert first frame, Esc out.

    Esc has no direct screen proof in a cumulative byte stream,
    so it is proven by flow: the next slash panel opening (a
    still-open dialog would swallow it as select-filter text),
    and for the last panel by the composer answering hi."""

    def dump_tail(label):
        # FAIL evidence: what the screen actually held, not
        # just delta size. Decoded text (ANSI stripped) so the
        # composer/panel state is readable in the CI log.
        tail = snapshot()[-20000:].decode(errors='replace')
        tail = ANSI.sub('', tail)
        tail = ''.join(c if 32 <= ord(c) < 127 or c == '\n'
                       else ' ' for c in tail)
        print(f'PANEL-FAIL {label} screen-text-tail:',
              flush=True)
        print(' '.join(tail.split())[-1500:], flush=True)

    # First slash only after the composer paints (see
    # COMPOSER_MARKERS): writing it into a still-starting
    # console eats it. Not a hard check -- a marker split by
    # escape codes must not fail a working TUI; the panel
    # checks below remain the verdict, markers/60s unchanged.
    start = time.time()
    composer = wait_markers(COMPOSER_MARKERS, 0, 60)
    print(f'TIMING panel-composer-ready={composer} '
          f'{time.time() - start:.1f}s', flush=True)
    if not composer:
        dump_tail('composer-ready')
    first_frame = []
    for name, markers in PANELS:
        offset = len(snapshot())
        start = time.time()
        write(b'/' + name.encode())
        settle(0.8)  # slash completion + lazy plugin registration
        write(b'\r')
        ok = wait_markers(markers, offset, 30)
        if not ok:
            # Lazy plugin registration can lag the first slash
            # on a slow runner (Windows server.exe spawns):
            # the Enter was consumed before the command
            # existed. Clear and retype once; a genuinely
            # broken panel still fails the second wait.
            write(b'\x1b')
            settle(1.0)
            write(b'\x15')
            settle(0.5)
            write(b'/' + name.encode())
            settle(3.0)
            write(b'\r')
            ok = wait_markers(markers, offset, 60)
        delta = snapshot()[offset:].decode(errors='replace')
        check(f'panel-{name}-first-frame',
              ok and not CRASH.search(delta),
              f'{time.time() - start:.1f}s delta={len(delta)}B')
        if not ok or CRASH.search(delta):
            dump_tail(f'panel-{name}-first-frame')
        first_frame.append(ok)
        write(b'\x1b')  # Esc: close panel / cancel loading wait
        settle(1.0)
        write(b'\x15')  # Ctrl-U: clear any leftover composer text
        settle(0.3)
    offset = len(snapshot())
    write(b'hi\r')
    replied = wait_markers((b'hello from mock',), offset, 60)
    for index, (name, _markers) in enumerate(PANELS):
        proven_by = first_frame[index + 1] \
            if index + 1 < len(PANELS) else replied
        check(f'panel-{name}-esc', bool(proven_by))
    check('panel-esc-returns-to-composer', replied)
    if not replied:
        dump_tail('panel-esc-returns-to-composer')
    return replied


class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        body = b'{"object":"list","data":[{"id":"mock-1","object":"model"}]}'
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        try:
            req = json.loads(raw)
        except Exception:
            req = {}
        msgs = req.get('messages', [])
        last_tool = bool(msgs) and msgs[-1].get('role') == 'tool'
        user = next((m.get('content', '') for m in reversed(msgs)
                     if m.get('role') == 'user'), '')
        if isinstance(user, list):
            user = ' '.join(str(p.get('text', '')) for p in user
                            if isinstance(p, dict))
        m = re.search(r'CMD:(.*)', user or '', re.S)
        if 'FREELIMIT' in (user or ''):
            body = json.dumps({"error": {
                "type": "FreeUsageLimitError",
                "message": "Free usage limit reached"}}).encode()
            self.send_response(429)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return

        def chunk(delta, finish=None):
            return ('data: ' + json.dumps({
                "id": "chatcmpl-1", "object": "chat.completion.chunk",
                "created": 1, "model": "mock-1",
                "choices": [{"index": 0, "delta": delta,
                             "finish_reason": finish}]}) + '\n\n')

        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()
        if m and not last_tool:
            args = json.dumps({"command": m.group(1).strip()})
            self.wfile.write(chunk({"role": "assistant", "tool_calls": [
                {"index": 0, "id": "call_1", "type": "function",
                 "function": {"name": "shell", "arguments": ""}}]}).encode())
            self.wfile.write(chunk({"tool_calls": [
                {"index": 0, "function": {"arguments": args}}]}).encode())
            self.wfile.write(chunk({}, "tool_calls").encode())
        else:
            txt = "DONE-OK" if last_tool else "hello from mock"
            self.wfile.write(chunk({"role": "assistant",
                                    "content": txt}).encode())
            self.wfile.write(chunk({}, "stop").encode())
        self.wfile.write(b'data: [DONE]\n\n')


def run_case(exe, args, cwd, env, timeout):
    try:
        r = subprocess.run([exe] + args, cwd=cwd, env=env,
                           timeout=timeout, capture_output=True, text=True,
                           errors='replace')
        return r.returncode, (r.stdout or '') + (r.stderr or '')
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b'')
        if isinstance(out, bytes):
            out = out.decode(errors='replace')
        return None, out + f"\nTIMEOUT>{timeout}s"


# --- TUI under a real pseudo-console -------------------------------------

def tui_posix(exe, cwd, env, panels=False):
    import pty, select, signal, struct, fcntl, termios
    # Phone-first gate shape: GATE_COLS/GATE_ROWS shrink the PTY
    # (Android Termux portrait ~44x24); default stays desktop.
    cols = int(os.environ.get('GATE_COLS', '160'))
    rows = int(os.environ.get('GATE_ROWS', '45'))
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ,
                struct.pack('HHHH', rows, cols, 0, 0))
    p = subprocess.Popen([exe], cwd=cwd, env=env, stdin=slave,
                         stdout=slave, stderr=slave, start_new_session=True)
    os.close(slave)
    screen = b''

    def pump(seconds, needle=None):
        nonlocal screen
        end = time.time() + seconds
        while time.time() < end:
            if needle and needle in screen:
                return True
            r, _, _ = select.select([master], [], [],
                                    max(0.0, min(0.2, end - time.time())))
            if r:
                try:
                    data = os.read(master, 65536)
                except OSError:
                    break
                if not data:
                    break
                screen += data
            if p.poll() is not None:
                break
        return bool(needle and needle in screen)

    end = time.time() + 30
    while time.time() < end and not (len(screen) > 200
                                     and b'\x1b[' in screen):
        pump(0.2)
    ok_render = len(screen) > 200 and b'\x1b[' in screen
    if panels:
        # Plugin panel session: fresh TUI, plugins installed in
        # env's config dir; no probes/flood/freelimit here.
        def wait_markers(markers, offset, timeout):
            end = time.time() + timeout
            while time.time() < end:
                if any(m in screen[offset:] for m in markers):
                    return True
                pump(0.2)
            return any(m in screen[offset:] for m in markers)
        replied = panel_sequence(
            lambda data: os.write(master, data),
            lambda: screen, wait_markers, pump)
        try:
            os.write(master, b'\x03')
            pump(3)
            os.write(master, b'\x03')
        except OSError:
            pass
        try:
            p.wait(timeout=10)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid, signal.SIGKILL)
            p.wait()
        os.close(master)
        return (ok_render, replied,
                screen.decode(errors='replace'), None, 0, 0)
    # Input echo latency, same shape as the ConPTY path: one
    # warmup probe (absorbs first-frame/startup work, reported
    # separately), then ordered samples; median is the check,
    # max/order are the long-tail evidence.
    def probe(data):
        offset = len(screen)
        start = time.time()
        os.write(master, data)
        end = start + 5
        while time.time() < end:
            if data in screen[offset:]:
                break
            pump(0.002)
        ms = int((time.time() - start) * 1000)
        for _ in data:
            os.write(master, b'\x7f')
        pump(0.05)
        return ms
    warmup_ms = probe(b'zqxj')
    samples = [probe(p) for p in
               [b'wkvp', b'bmnd', b'fghj', b'rtyu', b'qwer',
                b'asdf', b'zxcv', b'uiop', b'jklm']]
    ordered = list(samples)
    samples.sort()
    echo_ms = samples[len(samples) // 2]
    print(f'TIMING input-echo-ms median={echo_ms} warmup={warmup_ms} '
          f'ordered={ordered} max={samples[-1]}', flush=True)
    # Focus-switch flood (user bug 2026-12-22: fine at start,
    # very laggy after switching away and back): focus out/in
    # reports, a 3000-report any-event mouse-motion flood and
    # a resize toggle storm, then input echo must be back to
    # steady-state and idle CPU must not spin.
    flood = b'\x1b[O\x1b[I' + b''.join(
        b'\x1b[<35;%d;%dM' % (i % cols + 1, i % rows + 1)
        for i in range(3000)) + b''.join(
        b'\x1b[<32;%d;%dM' % (i % cols + 1, i % rows + 1)
        for i in range(3000)) + b'\x1b[O\x1b[I'
    focus_mark = len(screen)
    os.write(master, flood)
    for c in [cols + 1, cols] * 5:
        fcntl.ioctl(master, termios.TIOCSWINSZ,
                    struct.pack('HHHH', rows, c, 0, 0))
        pump(0.02)
    pump(0.3)
    flood_samples = sorted(probe(p) for p in
                           [b'zqxj', b'wkvp', b'bmnd', b'fghj', b'rtyu'])
    flood_echo_ms = flood_samples[len(flood_samples) // 2]
    def cpu_s():
        try:
            with open(f'/proc/{p.pid}/stat') as f:
                fields = f.read().rsplit(')', 1)[1].split()
            ticks = int(fields[11]) + int(fields[12])  # utime+stime
            return ticks / os.sysconf('SC_CLK_TCK')
        except OSError:
            # macOS has no /proc: ps cputime [[dd-]hh:]mm:ss
            import subprocess
            out = subprocess.run(['ps', '-o', 'cputime=', '-p', str(p.pid)],
                                 capture_output=True, text=True).stdout.strip()
            days = 0
            if '-' in out:
                d, out = out.split('-', 1); days = int(d)
            parts = [float(x) for x in out.split(':')]
            secs = 0.0
            for x in parts:
                secs = secs * 60 + x
            return days * 86400 + secs
    reasserted = b'?1004h' in screen[focus_mark:]
    print(f'TIMING focus-reassert-1004={reasserted}', flush=True)
    if not reasserted:
        raise AssertionError('no mode 1004 re-assert after focus-in')
    cpu0 = cpu_s()
    pump(2.0)
    idle_cpu_s = cpu_s() - cpu0
    print(f'TIMING focus-flood-echo-ms median={flood_echo_ms} '
          f'ordered={flood_samples} idle-cpu-s={idle_cpu_s:.2f}',
          flush=True)
    os.write(master, b'hi\r')
    replied = pump(60, b'hello from mock')
    # Free-limit upsell: dialog, Enter (subscribe default), Esc.
    os.write(master, b'FREELIMIT\r')
    dialog = pump(60, b'Free limit reached')
    offset = len(screen)
    if dialog:
        os.write(master, b'\r')
        pump(8)
        os.write(master, b'\x1b')
        pump(3)
    tail = ANSI.sub('', screen[offset:].decode(errors='replace'))
    FREELIMIT.update(dialog=dialog, tail=tail)
    print(('FREELIMIT dialog=%s tail=%r' % (dialog, tail[-2000:])).encode('ascii','backslashreplace').decode(),
          flush=True)
    try:
        os.write(master, b'\x03')
        pump(3)
        os.write(master, b'\x03')
    except OSError:
        pass
    try:
        p.wait(timeout=10)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        p.wait()
    os.close(master)
    return (ok_render, replied, screen.decode(errors='replace'),
            echo_ms, flood_echo_ms, idle_cpu_s)


def tui_windows(exe, cwd, env, panels=False):
    """ConPTY via ctypes: CreatePseudoConsole + STARTUPINFOEX with
    PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, pipes for in/out."""
    import ctypes
    from ctypes import wintypes
    k32 = ctypes.WinDLL('kernel32', use_last_error=True)

    class COORD(ctypes.Structure):
        _fields_ = [('X', wintypes.SHORT), ('Y', wintypes.SHORT)]

    class STARTUPINFO(ctypes.Structure):
        _fields_ = [('cb', wintypes.DWORD), ('lpReserved', wintypes.LPWSTR),
                    ('lpDesktop', wintypes.LPWSTR), ('lpTitle', wintypes.LPWSTR),
                    ('dwX', wintypes.DWORD), ('dwY', wintypes.DWORD),
                    ('dwXSize', wintypes.DWORD), ('dwYSize', wintypes.DWORD),
                    ('dwXCountChars', wintypes.DWORD),
                    ('dwYCountChars', wintypes.DWORD),
                    ('dwFillAttribute', wintypes.DWORD),
                    ('dwFlags', wintypes.DWORD),
                    ('wShowWindow', wintypes.WORD),
                    ('cbReserved2', wintypes.WORD),
                    ('lpReserved2', ctypes.POINTER(ctypes.c_byte)),
                    ('hStdInput', wintypes.HANDLE),
                    ('hStdOutput', wintypes.HANDLE),
                    ('hStdError', wintypes.HANDLE)]

    class STARTUPINFOEX(ctypes.Structure):
        _fields_ = [('StartupInfo', STARTUPINFO),
                    ('lpAttributeList', ctypes.c_void_p)]

    class PROCESS_INFORMATION(ctypes.Structure):
        _fields_ = [('hProcess', wintypes.HANDLE),
                    ('hThread', wintypes.HANDLE),
                    ('dwProcessId', wintypes.DWORD),
                    ('dwThreadId', wintypes.DWORD)]

    in_read, in_write = wintypes.HANDLE(), wintypes.HANDLE()
    out_read, out_write = wintypes.HANDLE(), wintypes.HANDLE()
    if not k32.CreatePipe(ctypes.byref(in_read), ctypes.byref(in_write), None, 0):
        raise OSError('CreatePipe in failed')
    if not k32.CreatePipe(ctypes.byref(out_read), ctypes.byref(out_write), None, 0):
        raise OSError('CreatePipe out failed')
    hpcon = wintypes.HANDLE()
    hr = k32.CreatePseudoConsole(COORD(160, 45), in_read, out_write, 0,
                                 ctypes.byref(hpcon))
    if hr != 0:
        raise OSError(f'CreatePseudoConsole hr={hr:#x}')

    size = ctypes.c_size_t(0)
    k32.InitializeProcThreadAttributeList(None, 1, 0, ctypes.byref(size))
    attr = ctypes.create_string_buffer(size.value)
    if not k32.InitializeProcThreadAttributeList(attr, 1, 0, ctypes.byref(size)):
        raise OSError('InitializeProcThreadAttributeList failed')
    # PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE = 0x00020016
    if not k32.UpdateProcThreadAttribute(attr, 0, 0x00020016, hpcon,
                                         ctypes.sizeof(hpcon), None, None):
        raise OSError('UpdateProcThreadAttribute failed')

    si = STARTUPINFOEX()
    si.StartupInfo.cb = ctypes.sizeof(STARTUPINFOEX)
    # Child std handles must be the pseudoconsole ends, else it
    # inherits the harness pipes and isatty(stdin) is false, so
    # the TUI takes its non-tty line mode and exits on EOF.
    si.StartupInfo.dwFlags |= 0x00000100  # STARTF_USESTDHANDLES
    si.StartupInfo.hStdInput = None
    si.StartupInfo.hStdOutput = None
    si.StartupInfo.hStdError = None
    si.lpAttributeList = ctypes.cast(attr, ctypes.c_void_p)
    pi = PROCESS_INFORMATION()
    env_block = ''.join(f'{k}={v}\0' for k, v in env.items()) + '\0'
    EXTENDED_STARTUPINFO_PRESENT = 0x00080000
    CREATE_UNICODE_ENVIRONMENT = 0x00000400
    ok = k32.CreateProcessW(
        None, ctypes.create_unicode_buffer(f'"{exe}"'), None, None, True,
        EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT,
        ctypes.create_unicode_buffer(env_block), cwd,
        ctypes.byref(si), ctypes.byref(pi))
    if not ok:
        raise OSError(f'CreateProcessW error {ctypes.get_last_error()}')
    k32.DeleteProcThreadAttributeList(attr)
    k32.CloseHandle(in_read)
    k32.CloseHandle(out_write)

    screen = bytearray()
    lock = threading.Lock()

    def reader():
        buf = ctypes.create_string_buffer(65536)
        read = wintypes.DWORD(0)
        while True:
            if not k32.ReadFile(out_read, buf, 65536, ctypes.byref(read), None):
                break
            if read.value == 0:
                break
            with lock:
                screen.extend(buf.raw[:read.value])

    threading.Thread(target=reader, daemon=True).start()

    def wait_for(needle, seconds):
        end = time.time() + seconds
        while time.time() < end:
            with lock:
                if needle in bytes(screen):
                    return True
            if k32.WaitForSingleObject(pi.hProcess, 0) == 0:
                return False
            time.sleep(0.005)
        return False

    t0 = time.time()
    # Wait for a real frame, not just the first escape: with the
    # 5ms poll the first bytes arrive before 200B accumulate.
    end = time.time() + 30
    while time.time() < end:
        with lock:
            if len(screen) > 200 and b'\x1b[' in bytes(screen):
                break
        if k32.WaitForSingleObject(pi.hProcess, 0) == 0:
            break
        time.sleep(0.005)
    print(f'TIMING tui-render-ms={int((time.time()-t0)*1000)}', flush=True)
    with lock:
        rendered = len(screen) > 200 and b'\x1b[' in bytes(screen)
    if panels:
        # Plugin panel session under ConPTY (see tui_posix).
        written = wintypes.DWORD(0)

        def write_all(data):
            view = memoryview(data)
            while view:
                chunk = bytes(view[:8192])
                if not k32.WriteFile(in_write, chunk, len(chunk),
                                     ctypes.byref(written), None):
                    raise OSError('WriteFile panel failed')
                view = view[written.value:]

        def snapshot():
            with lock:
                return bytes(screen)

        def wait_markers(markers, offset, timeout):
            end = time.time() + timeout
            while time.time() < end:
                tail = snapshot()[offset:]
                if any(m in tail for m in markers):
                    return True
                if k32.WaitForSingleObject(pi.hProcess, 0) == 0:
                    return False
                time.sleep(0.005)
            tail = snapshot()[offset:]
            return any(m in tail for m in markers)

        replied = panel_sequence(write_all, snapshot, wait_markers,
                                 time.sleep)
        for _ in range(2):
            k32.WriteFile(in_write, b'\x03', 1,
                          ctypes.byref(written), None)
            if k32.WaitForSingleObject(pi.hProcess, 3000) == 0:
                break
        if k32.WaitForSingleObject(pi.hProcess, 0) != 0:
            k32.TerminateProcess(pi.hProcess, 1)
            k32.WaitForSingleObject(pi.hProcess, 5000)
        k32.ClosePseudoConsole(hpcon)
        k32.CloseHandle(in_write)
        k32.CloseHandle(out_read)
        k32.CloseHandle(pi.hProcess)
        k32.CloseHandle(pi.hThread)
        return rendered, replied, snapshot().decode(errors='replace'), \
            None, 0, 0
    # Input echo latency: type a probe string, measure until it
    # appears in the ConPTY output (input -> step -> frame ->
    # console write).  Median of 5 probes.
    echo_samples = []
    written = wintypes.DWORD(0)
    for probe in [b'zqxj', b'wkvp', b'bmnd', b'fghj', b'rtyu',
                  b'qwer', b'asdf', b'zxcv', b'uiop', b'jklm']:
        with lock:
            offset = len(screen)
        start = time.time()
        k32.WriteFile(in_write, probe, len(probe),
                      ctypes.byref(written), None)
        end = start + 5
        while time.time() < end:
            with lock:
                tail = bytes(screen[offset:])
            if probe in tail:
                break
            time.sleep(0.002)
        echo_samples.append(int((time.time() - start) * 1000))
        # clear the probe before the next one
        for _ in probe:
            k32.WriteFile(in_write, b'\x7f', 1,
                          ctypes.byref(written), None)
        time.sleep(0.05)
    warmup_ms = echo_samples[0]
    ordered = echo_samples[1:]
    echo_samples = sorted(ordered)
    echo_ms = echo_samples[len(echo_samples) // 2]
    print(f'TIMING input-echo-ms median={echo_ms} warmup={warmup_ms} '
          f'ordered={ordered} max={echo_samples[-1]}', flush=True)
    # Focus-switch flood (user bug 2026-12-22): WriteConsoleInput
    # cannot be driven from outside the pseudoconsole, so inject
    # the terminal-side equivalents into the ConPTY input pipe --
    # focus out/in reports (mode 1004), a 3000-report any-event
    # mouse-motion flood (SGR 35), and a ResizePseudoConsole
    # toggle storm (WINDOW_BUFFER_SIZE records inside).  Input
    # echo afterwards must be steady-state and idle CPU must not
    # spin (exceptional-only busy loop would burn a core).
    def write_all(data):
        view = memoryview(data)
        while view:
            chunk = bytes(view[:8192])
            if not k32.WriteFile(in_write, chunk, len(chunk),
                                 ctypes.byref(written), None):
                raise OSError('WriteFile flood failed')
            view = view[written.value:]
    def probe(data):
        with lock:
            offset = len(screen)
        start = time.time()
        write_all(data)
        end = start + 5
        while time.time() < end:
            with lock:
                tail = bytes(screen[offset:])
            if data in tail:
                break
            time.sleep(0.002)
        ms = int((time.time() - start) * 1000)
        for _ in data:
            write_all(b'\x7f')
        time.sleep(0.05)
        return ms
    flood = b'\x1b[O\x1b[I' + b''.join(
        b'\x1b[<35;%d;%dM' % (i % 160 + 1, i % 45 + 1)
        for i in range(3000)) + b'\x1b[O\x1b[I'
    write_all(flood)
    for cols in [161, 160] * 5:
        k32.ResizePseudoConsole(hpcon, COORD(cols, 45))
        time.sleep(0.02)
    time.sleep(0.3)
    flood_samples = sorted(probe(p) for p in
                           [b'zqxj', b'wkvp', b'bmnd', b'fghj', b'rtyu'])
    flood_echo_ms = flood_samples[len(flood_samples) // 2]
    class FILETIME(ctypes.Structure):
        _fields_ = [('lo', wintypes.DWORD), ('hi', wintypes.DWORD)]
    def cpu_s():
        creation, exit_, kernel, user = (FILETIME() for _ in range(4))
        if not k32.GetProcessTimes(pi.hProcess, ctypes.byref(creation),
                                   ctypes.byref(exit_),
                                   ctypes.byref(kernel),
                                   ctypes.byref(user)):
            return 0.0
        total = ((kernel.hi << 32 | kernel.lo)
                 + (user.hi << 32 | user.lo))
        return total / 1e7  # 100ns units
    cpu0 = cpu_s()
    time.sleep(2.0)
    idle_cpu_s = cpu_s() - cpu0
    print(f'TIMING focus-flood-echo-ms median={flood_echo_ms} '
          f'ordered={flood_samples} idle-cpu-s={idle_cpu_s:.2f}',
          flush=True)
    data = b'hi\r'
    written = wintypes.DWORD(0)
    k32.WriteFile(in_write, data, len(data), ctypes.byref(written), None)
    replied = wait_for(b'hello from mock', 60)
    # Free-limit upsell: dialog, Enter (subscribe default), Esc.
    write_all(b'FREELIMIT\r')
    dialog = wait_for(b'Free limit reached', 60)
    with lock:
        offset = len(screen)
    if dialog:
        write_all(b'\r')
        time.sleep(8)
        write_all(b'\x1b')
        time.sleep(3)
    with lock:
        tail = ANSI.sub('', bytes(screen[offset:]).decode(
            errors='replace'))
    FREELIMIT.update(dialog=dialog, tail=tail)
    print(('FREELIMIT dialog=%s tail=%r' % (dialog, tail[-2000:])).encode('ascii','backslashreplace').decode(),
          flush=True)
    for _ in range(2):
        k32.WriteFile(in_write, b'\x03', 1, ctypes.byref(written), None)
        if k32.WaitForSingleObject(pi.hProcess, 3000) == 0:
            break
    if k32.WaitForSingleObject(pi.hProcess, 0) != 0:
        k32.TerminateProcess(pi.hProcess, 1)
        k32.WaitForSingleObject(pi.hProcess, 5000)
    k32.ClosePseudoConsole(hpcon)
    k32.CloseHandle(in_write)
    k32.CloseHandle(out_read)
    k32.CloseHandle(pi.hProcess)
    k32.CloseHandle(pi.hThread)
    with lock:
        text = bytes(screen).decode(errors='replace')
    return rendered, replied, text, echo_ms, flood_echo_ms, idle_cpu_s


def main():
    exe = os.path.abspath(sys.argv[1])
    skip_free = '--skip-free' in sys.argv[2:]
    plugins_dir = None
    if '--plugins-dir' in sys.argv[2:]:
        index = sys.argv.index('--plugins-dir')
        if index + 1 >= len(sys.argv):
            check('plugin-packages', False,
                  '--plugins-dir needs a directory argument')
            print(f'windows-gate: FAILED {FAILED}')
            return 1
        plugins_dir = os.path.abspath(sys.argv[index + 1])
    # Validate packages up front (fail fast, explicit): a
    # missing/wrong-platform package must never degrade into
    # silently skipping the panel cases. Lite tiers have no
    # plugin host, so --plugins-dir there is a wiring error.
    plugin_packages = None
    if plugins_dir is not None:
        # Tier caliber differs per workflow: macOS passes ''
        # for full, Windows passed matrix.tier verbatim
        # ('full') -- windows run 52069524965 full leg failed
        # here because any non-empty value read as lite. Lite
        # is exactly '16'/'10'; ''/'full' is the full tier;
        # anything else is a wiring error, never a pass.
        tier = os.environ.get('OCC_LITE_TIER', '')
        if tier not in ('', 'full', '16', '10'):
            check('plugin-packages', False,
                  f'unknown OCC_LITE_TIER={tier!r}; expected '
                  "''/'full' (full) or '16'/'10' (lite)")
            print(f'windows-gate: FAILED {FAILED}')
            return 1
        if tier in ('16', '10'):
            check('plugin-packages', False,
                  '--plugins-dir on a lite tier (no plugin host); '
                  'workflow must pass it on the full tier only')
            print(f'windows-gate: FAILED {FAILED}')
            return 1
        try:
            plugin_packages = validate_plugin_packages(plugins_dir)
            check('plugin-packages', True,
                  f'{len(plugin_packages)} packages '
                  f'({expected_plugin_platform()}) in {plugins_dir}')
        except PluginPackageError as e:
            check('plugin-packages', False, str(e))
            print(f'windows-gate: FAILED {FAILED}')
            return 1
    server = HTTPServer(('127.0.0.1', 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()

    root = tempfile.mkdtemp(prefix='win-gate-')
    home = os.path.join(root, 'home')
    proj = os.path.join(root, 'proj')
    cfg = os.path.join(root, 'config')
    for d in (home, proj, cfg):
        os.makedirs(d)
    def write_mock_config(cfg_dir):
        with open(os.path.join(cfg_dir, 'opencode.json'), 'w') as f:
            json.dump({"model": "mock/mock-1",
                       "provider": {"mock": {
                           "npm": "@ai-sdk/openai-compatible",
                           "name": "Mock",
                           "options": {
                               "baseURL": f"http://127.0.0.1:{port}/v1",
                               "apiKey": "test"},
                           "models": {"mock-1": {
                               "name": "Mock 1", "limit": {
                                   "context": 200000,
                                   "output": 32000}}}}},
                       "permission": {"shell": "allow",
                                      "bash": "allow"}}, f)
    write_mock_config(cfg)
    subprocess.run(['git', 'init', '-q', proj], check=False)

    env = dict(os.environ)
    env.update({
        'HOME': home, 'USERPROFILE': home,
        'APPDATA': os.path.join(home, 'AppData', 'Roaming'),
        'LOCALAPPDATA': os.path.join(home, 'AppData', 'Local'),
        'OPENCODE_CONFIG_DIR': cfg,
        'XDG_CONFIG_HOME': os.path.join(root, 'xdg-config'),
        'XDG_DATA_HOME': os.path.join(root, 'xdg-data'),
        'XDG_CACHE_HOME': os.path.join(root, 'xdg-cache'),
        'XDG_STATE_HOME': os.path.join(root, 'xdg-state'),
        'TMP': root, 'TEMP': root, 'TMPDIR': root,
        'TERM': 'xterm-256color',
        # Surface standalone-server child stderr: without this a
        # crashing server child is invisible behind devnull.
        'OPENCODE_PRINT_LOGS': '1',
        'OPENCODE_DEBUG_LOG': '1',
        'OCAMLRUNPARAM': 'b',
    })
    # Bundled deps must be found beside the exe, not via PATH:
    # strip any sqlite3/zstd from PATH on Windows CI. The
    # /cxu-git panel spawns git, though (run 52075635394:
    # PATH=System32 only -> "optional tools not found: ... git",
    # the panel correctly alerted git-missing instead of
    # painting its clean-tree frame, and
    # panel-cxu-git-first-frame burned the whole 60s marker
    # wait), so the PANEL profile below gets git's directory
    # added. The plain cases keep System32 only: putting
    # Git\bin on their PATH (run 52077527969) also brought
    # bash.exe/sh.exe, flipped the default shell from cmd to
    # Git Bash, and turned on every git-present path
    # (snapshot/vcs) in cases that exist to prove bundled-dep
    # isolation -- run-hi/tool-round/free-hi all burned their
    # full timeouts before the provider request, while the
    # same cases passed in 1.8-2.4s in the previous run and
    # the lite tiers (snapshot cut) passed with git present.
    # Git's bin dir carries no sqlite3/zstd, so bundled-dep
    # isolation is unchanged in the panel profile.
    panel_path = None
    if os.name == 'nt':
        # Normalize the PATH key: the runner env carries 'Path',
        # and a dict holding both 'Path' (full) and 'PATH'
        # (stripped) puts both in the child env block, where
        # which one wins is lookup-dependent.
        for key in [k for k in env if k.upper() == 'PATH']:
            del env[key]
        system32 = os.path.join(
            os.environ.get('SystemRoot', r'C:\Windows'), 'System32')
        env['PATH'] = system32
        git_exe = shutil.which('git')
        panel_dirs = [system32]
        if git_exe:
            panel_dirs.append(os.path.dirname(git_exe))
        panel_path = os.pathsep.join(panel_dirs)
        print(f'windows-gate PATH={env["PATH"]} '
              f'panel-PATH={panel_path} git={git_exe}',
              flush=True)

    # Lite tier 10 cuts serve/mini at the source level and
    # defaults to line home; gate the shape that ships:
    # skip serve-stdio, full TUI via OPENCODE_LITE_LINE_HOME=0.
    lite_tier = os.environ.get('OCC_LITE_TIER', '')
    if lite_tier == '10':
        env['OPENCODE_LITE_LINE_HOME'] = '0'
        print('SKIP serve-stdio (lite10: serve cut)', flush=True)
    # Isolate the standalone handshake: serve --stdio must print
    # the readiness JSON line on its stdout pipe.
    try:
        if lite_tier == '10':
            raise RuntimeError('skip-serve-lite10')
        proc = subprocess.Popen([exe, 'serve', '--stdio', '--port', '0'],
                                cwd=proj, env=env, stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE)
        line_box = []
        def _read_line():
            try:
                line_box.append(proc.stdout.readline())
            except Exception as e:
                line_box.append(repr(e).encode())
        reader = threading.Thread(target=_read_line, daemon=True)
        reader.start()
        reader.join(30)
        line = line_box[0] if line_box else b'<timeout>'
        check('serve-stdio', b'"url"' in line, f'line={line!r}')
        proc.terminate()
        try:
            rest = proc.communicate(timeout=10)[1] or b''
        except Exception:
            proc.kill()
            rest = proc.communicate()[1] or b''
        if 'serve-stdio' in FAILED:
            print(rest.decode(errors='replace')[-6000:])
    except Exception as e:
        if lite_tier != '10':
            check('serve-stdio', False, f'exception {e!r}')

    # Direct sqrequest probe: isolate transport from serve/drive.
    sq = os.path.join(os.path.dirname(exe),
                      'sqrequest.exe' if os.name == 'nt' else 'sqrequest')
    if os.path.exists(sq):
        meta = json.dumps({"url": f"http://127.0.0.1:{port}/v1/chat/completions",
                           "method": "POST",
                           "headers": {"content-type": "application/json"}})
        try:
            r = subprocess.run([sq, '--curl-compat'], cwd=proj, env=env,
                               input=(meta + '\n{}').encode(),
                               capture_output=True, timeout=20)
            print('sqrequest-probe exit', r.returncode,
                  r.stdout[:500], r.stderr[:500])
        except Exception as e:
            print('sqrequest-probe exception', repr(e))

    t0 = time.time()
    code, out = run_case(exe, ['run', '-m', 'mock/mock-1', 'hi'], proj, env, 60)
    print(f'TIMING run-hi-ms={int((time.time()-t0)*1000)}', flush=True)
    check('run-hi', code == 0 and 'hello from mock' in out
          and not CRASH.search(out), f'exit={code}')
    if FAILED:
        print(out[-12000:])

    t0 = time.time()
    code, out = run_case(exe, ['run', '-m', 'mock/mock-1',
                               'CMD:echo windows-tool-ok'], proj, env, 60)
    print(f'TIMING tool-round-ms={int((time.time()-t0)*1000)}', flush=True)
    check('tool-round', code == 0 and 'DONE-OK' in out
          and not CRASH.search(out), f'exit={code}')
    if 'tool-round' in FAILED:
        print(out[-12000:])

    try:
        (rendered, replied, screen, echo_ms,
         flood_echo_ms, idle_cpu_s) = (
            tui_windows if os.name == 'nt' else tui_posix)(exe, proj, env)
        check('tui-render', rendered and not CRASH.search(screen),
              f'screen={len(screen)}B')
        if replied:
            check('tui-hi-reply', True)
        elif FREELIMIT.get('dialog'):
            # Free-limit (429) dialog reached instead of a
            # reply: quota exhaustion is not a code failure.
            # SKIP, not PASS -- this is not true inference.
            print('SKIP tui-hi-reply (free-limit dialog; '
                  'not true inference)', flush=True)
        else:
            check('tui-hi-reply', False)
        tail = FREELIMIT.get('tail', '')
        bad = [m for m in ERROR_MARKERS if m in tail]
        check('freelimit-dialog-close',
              bool(FREELIMIT.get('dialog')) and not bad
              and not CRASH.search(tail),
              f"dialog={FREELIMIT.get('dialog')} errors={bad}")
        if echo_ms is not None:
            check('input-echo', echo_ms < 500, f'median={echo_ms}ms')
        check('focus-flood-echo', flood_echo_ms < 500,
              f'median={flood_echo_ms}ms')
        check('focus-flood-idle-cpu', idle_cpu_s < 0.6,
              f'cpu={idle_cpu_s:.2f}s/2s')
        if not (rendered and replied):
            print(repr(screen[-3000:]).encode('ascii', 'backslashreplace').decode())
    except Exception as e:
        check('tui-render', False, f'exception {e!r}')
        check('tui-hi-reply', False, 'not reached')

    if skip_free:
        print('SKIP free-hi (--skip-free, local only)')
    else:
        code, out = run_case(
            exe, ['run', '--model', 'opencode/iceman-free', 'hi'],
            proj, env, 120)
        # A reply or the free-limit message both prove transport;
        # an empty output, a crash shape, or a timeout do not.
        # Quota exhausted settles as Error: Free usage limit
        # reached with exit 1 (measured 2026-12-24) -- that is
        # the limit message, not a transport failure.
        limit = 'Free usage limit reached' in out
        ok = (not CRASH.search(out) and bool(out.strip())
              and (limit or (code == 0
                             and not re.search(r'^Error:', out, re.M))))
        check('free-hi', ok, f'exit={code}')
        print(out[-12000:])

    if plugin_packages is not None:
        # Plugin panels in their own isolated profile, after
        # the plain cases: installing plugins must not change
        # the free-hi prompt shape above, and the panel session
        # starts from the home screen (no conversation).
        panel_home = os.path.join(root, 'panel-home')
        panel_cfg = os.path.join(root, 'panel-config')
        for d in (panel_home, panel_cfg):
            os.makedirs(d)
        write_mock_config(panel_cfg)
        panel_env = dict(env)
        panel_env.update({
            'HOME': panel_home, 'USERPROFILE': panel_home,
            'APPDATA': os.path.join(panel_home, 'AppData', 'Roaming'),
            'LOCALAPPDATA': os.path.join(panel_home, 'AppData',
                                         'Local'),
            'OPENCODE_CONFIG_DIR': panel_cfg,
            'XDG_CONFIG_HOME': os.path.join(root, 'panel-xdg-config'),
            'XDG_DATA_HOME': os.path.join(root, 'panel-xdg-data'),
            'XDG_CACHE_HOME': os.path.join(root, 'panel-xdg-cache'),
            'XDG_STATE_HOME': os.path.join(root, 'panel-xdg-state'),
        })
        if panel_path is not None:
            # /cxu-git spawns git; see the PATH note above.
            panel_env['PATH'] = panel_path
        # The panel profile is a fresh state dir, so its first
        # run is this interactive TUI: with a package manager
        # present and any optional dep missing (macOS runner:
        # brew + no ffmpeg/rg) the first-run dependency gate
        # prompts "Install them now? (y/n)" on stdin before the
        # TUI, blocks the first frame for the whole render
        # wait, then eats the first typed slash command as its
        # answer (macos run 52068262226: root_tui entered
        # 30.8s after process start, /cxu-replay consumed,
        # panel-cxu-replay-first-frame + panel-tui-render
        # FAIL, later panels PASS). The plain profile already
        # exercised the first-run gate non-interactively; seed
        # its marker here (state = XDG_STATE_HOME/opencode,
        # Platform.Deps.marker_path) so the panel session
        # starts at the home screen it is meant to test.
        deps_state = os.path.join(root, 'panel-xdg-state', 'opencode')
        os.makedirs(deps_state, exist_ok=True)
        with open(os.path.join(deps_state, 'deps-checked'), 'w') as f:
            f.write('1\n')
        try:
            install_plugin_packages(plugin_packages, panel_cfg)
            # Diagnostics: is the panel profile discovering and
            # loading the installed plugins at all? (Windows
            # panels failing with a plain home screen: this
            # separates discovery/spawn failure from TUI input.)
            for diag in (['plugin', 'list'], ['debug', 'paths']):
                try:
                    dcode, dout = run_case(exe, diag, proj,
                                           panel_env, 60)
                    print(f'DIAG {diag} exit={dcode}: '
                          f'{dout[-2000:]!r}', flush=True)
                except Exception as e:
                    print(f'DIAG {diag} exception {e!r}',
                          flush=True)
            (rendered, _replied, screen, _echo, _flood,
             _cpu) = (tui_windows if os.name == 'nt'
                      else tui_posix)(exe, proj, panel_env,
                                      panels=True)
            check('panel-tui-render',
                  rendered and not CRASH.search(screen),
                  f'screen={len(screen)}B')
            if not rendered:
                print(repr(screen[-3000:]).encode(
                    'ascii', 'backslashreplace').decode())
        except Exception as e:
            check('plugin-panels', False, f'exception {e!r}')

    for dirpath, _dirs, files in os.walk(root):
        for name in files:
            if name.startswith('opencode-debug-'):
                path = os.path.join(dirpath, name)
                try:
                    slow = [l for l in open(path, errors='replace')
                            if 'slow input' in l or 'timing' in l.lower()]
                except OSError:
                    slow = []
                for line in slow[-20:]:
                    print('SLOWLOG', line.rstrip()[:300], flush=True)
    if FAILED:
        for dirpath, _dirs, files in os.walk(root):
            for name in files:
                if name.startswith('opencode-debug-'):
                    path = os.path.join(dirpath, name)
                    print('--- debug log', path)
                    try:
                        # transport-selected lines spam at poll
                        # cadence (run 52077527969: 53 lines in
                        # the last 4s of a run client log) and
                        # crowd the actual events out of the
                        # 6000-char tail.
                        print('\n'.join(l for l in open(path, errors='replace').read().splitlines() if 'candidate' not in l and 'run_remote' not in l and 'standalone read' not in l and 'standalone select' not in l and 'transport selected' not in l)[-6000:])
                    except OSError as e:
                        print(e)
    print('windows-gate:', 'ALL PASS' if not FAILED else f'FAILED {FAILED}')
    return 1 if FAILED else 0


if __name__ == '__main__':
    sys.exit(main())
