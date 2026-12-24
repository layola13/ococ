#!/bin/sh
set -e
# Lite 10M stage 4: musl static ET_EXEC experiment (x86_64).
# Local lion host has no musl toolchain and no docker, so this
# runs in Alpine CI like the Android musl route
# (android-musl-build.sh), minus the Android-only static-pie /
# PT_PHDR / entry-stub constraints: plain -static -no-pie
# (OCC_STATIC=1 OCC_NO_PIE=1, see bin/link_flags.ml).
export CFLAGS=-std=gnu17
apk add --no-cache ocaml dune opam musl-dev gcc build-base linux-headers \
  git python3 sqlite zstd ca-certificates file
opam init --bare --disable-sandboxing -y
opam switch create musl ocaml-base-compiler.4.14.1 -y
opam install -y dune uutf
export OCC_STATIC=1 OCC_NO_PIE=1 OCC_LITE_COMPACT=1
opam exec -- dune build --profile release bin/main.exe
mkdir -p /tmp/lite-musl
cp _build/default/bin/main.exe /tmp/lite-musl/opencode-fast
cp catalog/catalog.bin /tmp/lite-musl/
strip /tmp/lite-musl/opencode-fast
file /tmp/lite-musl/opencode-fast
stat -c 'strip bytes: %s' /tmp/lite-musl/opencode-fast
/tmp/lite-musl/opencode-fast --version
cp /tmp/lite-musl/opencode-fast /work/lite-musl-opencode-fast
# Idle measurement, same shape as the local harness: 160x45 pty,
# fresh HOME, 15s settle, smaps_rollup of the pane process.
python3 - <<'PYEOF'
import os, pty, time, select, signal, shutil, fcntl, termios, struct
for run in range(3):
    home = f"/tmp/lite-musl-home{run}"
    shutil.rmtree(home, ignore_errors=True); os.makedirs(home + "/proj")
    env = dict(os.environ, HOME=home, TERM="xterm-256color")
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(home + "/proj")
        os.execve("/tmp/lite-musl/opencode-fast", ["opencode-fast"], env)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
    out = b""; t0 = time.time()
    while time.time() - t0 < 15:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try: out += os.read(fd, 65536)
            except OSError: break
    roll = {}
    for line in open(f"/proc/{pid}/smaps_rollup"):
        p = line.split()
        if len(p) >= 2 and p[0].endswith(":"): roll[p[0][:-1]] = int(p[1])
    print(f"musl-static-exec run{run} RSS={roll.get('Rss')} PSS={roll.get('Pss')} "
          f"Anon={roll.get('Anonymous')} out={len(out)}B", flush=True)
    os.kill(pid, signal.SIGKILL); os.waitpid(pid, 0)
PYEOF
