#!/usr/bin/env python3
"""--doctor mock check: fake CLIs on PATH, missing-tool prompt a/s/m."""
import os, stat, subprocess, sys, tempfile

BIN = sys.argv[1] if len(sys.argv) > 1 else "_build/default/bin/main.exe"

def fake(dirpath, name, version):
    p = os.path.join(dirpath, name)
    with open(p, "w") as f:
        f.write(f"#!/bin/sh\necho '{name} {version}'\n")
    os.chmod(p, 0o755)

with tempfile.TemporaryDirectory() as td:
    fake(td, "codex", "0.157.1")
    fake(td, "claude", "2.1.347")
    fake(td, "agy", "1.5.30")
    env = dict(os.environ, PATH=td, OCOC_DOCTOR_ONLY_PATH="1",
               OCOC_DOCTOR_INTERACT="1", HOME=td)
    # default skip
    r = subprocess.run([BIN, "--doctor"], input="s\n", capture_output=True,
                       text=True, env=env, timeout=60)
    out = r.stdout
    assert r.returncode == 0, r.stderr
    assert "Codex CLI" in out and "v0.157.1" in out, out
    assert "Claude CLI" in out and "v2.1.347" in out, out
    assert "Antigravity CLI" in out and "v1.5.30" in out, out
    assert "Bun" not in out, out
    assert "Muse CLI" in out and "dev.meta.ai" in out, out
    assert "MiniAgent (Built-in)" in out and "[BUILTIN]" in out, out
    assert "FreeHand (Built-in)" in out and "v0.1.0" in out, out
    assert "Tools needing attention" in out and "Muse CLI" in out, out
    assert "Auto-install" in out and "Skip" in out, out
    # manual listing
    r = subprocess.run([BIN, "--doctor"], input="m\n", capture_output=True,
                       text=True, env=env, timeout=60)
    assert "npm install -g" in r.stdout, r.stdout
    # non-interactive: no prompt block, still lists
    env2 = dict(env); env2.pop("OCOC_DOCTOR_INTERACT")
    r = subprocess.run([BIN, "--doctor"], input="", capture_output=True,
                       text=True, env=env2, timeout=60)
    assert r.returncode == 0 and "Select an action" not in r.stdout, r.stdout
    # normal startup does not detect: --version has no doctor output
    r = subprocess.run([BIN, "--version"], capture_output=True, text=True,
                       env=env, timeout=60)
    assert "Doctor" not in r.stdout, r.stdout
print("DOCTOR CHECK OK")
