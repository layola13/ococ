#!/usr/bin/env python3
"""Idle-RSS measurement for lite builds (POSIX: Linux + macOS).

Starts the staged binary under a real pty (160x45) with a fresh
HOME, lets it settle, and samples resident set size of the main
process.  Default environment on purpose: the lite10 line home is
the shipped entry point, so that is what gets measured (and its
banner/prompt output doubles as a default-entry smoke check --
the windows_gate TUI case runs with OPENCODE_LITE_LINE_HOME=0
because its screen assertions target the full TUI).

RSS source: Linux /proc/<pid>/status VmRSS; macOS `ps -o rss=`
(KiB in both cases).  Main process only; helper children
(sqrequest etc.) are not spawned at the idle home screen.

Usage:
  python3 bench/lite_idle.py stage/opencode-fast --tier 16
  python3 bench/lite_idle.py stage/opencode-fast --tier 10 \
      --max-mib 13.0

Exit status: 0 ok; 1 median RSS above --max-mib (sanity bound,
only when given); 2 the binary died or produced no output.
"""
import argparse
import os
import statistics
import subprocess
import sys
import tempfile
import time


def rss_kib(pid):
    try:
        with open(f'/proc/{pid}/status') as f:
            for line in f:
                if line.startswith('VmRSS:'):
                    return int(line.split()[1])
    except OSError:
        pass
    # macOS (and any POSIX without /proc): ps reports KiB.
    out = subprocess.run(['ps', '-o', 'rss=', '-p', str(pid)],
                         capture_output=True, text=True).stdout.strip()
    return int(out) if out else None


def one_run(exe, settle, cols, rows):
    import fcntl
    import pty
    import select
    import signal
    import struct
    import termios

    home = tempfile.mkdtemp(prefix='lite-idle-home-')
    work = tempfile.mkdtemp(prefix='lite-idle-cwd-')
    env = dict(os.environ)
    env['HOME'] = home
    env['TERM'] = 'xterm-256color'
    # Measure the shipped default entry point, never an opt-out
    # inherited from the caller's environment.
    env.pop('OPENCODE_LITE_LINE_HOME', None)
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ,
                struct.pack('HHHH', rows, cols, 0, 0))
    p = subprocess.Popen([exe], cwd=work, env=env, stdin=slave,
                         stdout=slave, stderr=slave,
                         start_new_session=True)
    os.close(slave)
    out_bytes = 0
    tail = b''
    try:
        end = time.time() + settle
        while time.time() < end:
            if p.poll() is not None:
                break
            r, _, _ = select.select(
                [master], [], [],
                max(0.0, min(0.25, end - time.time())))
            if r:
                try:
                    data = os.read(master, 65536)
                except OSError:
                    break
                if not data:
                    break
                out_bytes += len(data)
                tail = (tail + data)[-4096:]
        if p.poll() is not None:
            raise RuntimeError(
                f'exe exited during settle rc={p.returncode} '
                f'out={out_bytes}B tail={tail!r}')
        if out_bytes == 0:
            raise RuntimeError('exe produced no output at idle home')
        # Min of 3 samples 1s apart: idle RSS should be flat;
        # min drops any transient page-in from the last drain.
        samples = []
        for i in range(3):
            if i:
                time.sleep(1.0)
                # Keep draining so a chatty TUI never blocks on
                # a full pty buffer while we sample.
                while True:
                    r, _, _ = select.select([master], [], [], 0)
                    if not r:
                        break
                    try:
                        if not os.read(master, 65536):
                            break
                    except OSError:
                        break
            kib = rss_kib(p.pid)
            if kib is None:
                raise RuntimeError(f'cannot read RSS for pid {p.pid}')
            samples.append(kib)
        return min(samples) / 1024.0, out_bytes
    finally:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass
        try:
            p.wait(timeout=10)
        except subprocess.TimeoutExpired:
            pass
        os.close(master)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('exe', help='path to staged opencode-fast binary')
    ap.add_argument('--tier', type=int, default=None,
                    help='lite tier (16 or 10), for the report line')
    ap.add_argument('--max-mib', type=float, default=None,
                    help='fail if median idle RSS exceeds this (MiB)')
    ap.add_argument('--runs', type=int, default=3)
    ap.add_argument('--settle', type=float, default=15.0,
                    help='seconds to settle before sampling')
    ap.add_argument('--cols', type=int, default=160)
    ap.add_argument('--rows', type=int, default=45)
    args = ap.parse_args()

    exe = os.path.abspath(args.exe)
    if not os.access(exe, os.X_OK):
        print(f'lite-idle: {exe} is not executable', file=sys.stderr)
        return 2
    results = []
    for i in range(args.runs):
        try:
            mib, out_bytes = one_run(exe, args.settle,
                                     args.cols, args.rows)
        except RuntimeError as e:
            print(f'lite-idle run {i + 1}: FAILED {e}',
                  file=sys.stderr, flush=True)
            return 2
        results.append(mib)
        print(f'lite-idle run {i + 1}: rss={mib:.2f} MiB '
              f'out={out_bytes}B', flush=True)
    median = statistics.median(results)
    label = f'lite{args.tier}' if args.tier else 'lite'
    print(f'LITE-IDLE {label} median={median:.2f} MiB '
          f'max={max(results):.2f} MiB runs={args.runs} '
          f'settle={args.settle:.0f}s pty={args.cols}x{args.rows}',
          flush=True)
    if args.max_mib is not None and median > args.max_mib:
        print(f'lite-idle: median {median:.2f} MiB exceeds sanity '
              f'bound {args.max_mib:.2f} MiB', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
