#!/usr/bin/env python3
"""Shared cxu-web bench harness: web-backend install + spawn.

Since 0.1.253 the cxu-web back end is the cxu plugin package's
web-backend process; core serve only reverse-proxies /api/* to
it once it registers. Bench scripts that start serve alone get
401 on every /api/* call (found 2027-01-01 local reverify).
Every cxu_web_*_check.py must therefore install the back end
into the isolated HOME and spawn it the way /cxu-web on does
(boot check caliber), or, for TUI-driven checks, at least
install it where the plugin looks (plugins/cxu/web-backend).
"""
import os, shutil, subprocess, sys

def backend_source(repo):
    """In-tree web-backend binary, building the cxu plugin
    package first when it is not there (CI builds packages
    before the boot gate, which leaves the binary in-tree)."""
    backend = os.path.join(repo, "plugins/cxu/web-backend")
    if not os.path.exists(backend):
        subprocess.run(["bash", "plugins/cxu/build.sh"], cwd=repo,
                       check=False)
    return backend if os.path.exists(backend) else None

def install_backend(repo, cfg):
    """Copy web-backend to <cfg>/plugins/cxu/web-backend (the
    path the plugin's spawn search checks). Returns the
    installed path, or None with the reason printed."""
    backend = backend_source(repo)
    if backend is None:
        print("missing cxu web-backend binary (build plugins/cxu first)")
        return None
    dest = os.path.join(cfg, "plugins/cxu/web-backend")
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    shutil.copy(backend, dest)
    os.chmod(dest, 0o755)
    return dest

def spawn_backend(repo, cfg, env, port, cwd):
    """Install + spawn web-backend against the bench serve on
    port, parented to this bench process. Returns the Popen,
    or None when the binary is unavailable."""
    dest = install_backend(repo, cfg)
    if dest is None:
        return None
    benv = dict(env, PLUGIN_WEB_HOST_PORT=str(port),
                PLUGIN_WEB_PARENT_PID=str(os.getpid()))
    return subprocess.Popen([dest], cwd=cwd, env=benv,
                            stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)

def stop_backend(proc):
    if proc is None:
        return
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except Exception:
        proc.kill()

def repo_version(repo):
    """Internal UI version from lib/build_version.ml; the
    web-backend identity check compares it against the
    installed plugin VERSION, so bench installs must carry
    the real one, not a bench placeholder."""
    import re
    try:
        text = open(os.path.join(repo, "lib/build_version.ml")).read()
        m = re.search(r'ui_version = "([0-9.]+)"', text)
        if m:
            return m.group(1)
    except Exception:
        pass
    return "0.0.0-bench"

def install_cxu_plugin(repo, cfg, version=None):
    """Install the cxu plugin package layout (package.sh
    caliber) into <cfg>/plugins/cxu for TUI-driven checks:
    server/tui/frontend/cxu/web-backend + web asset + locales
    + VERSION/manifest. The pre-0.1.253 plugins/cxu-web shim
    layout no longer registers /cxu-web. Returns plugdir or
    None."""
    import json
    if version is None:
        version = repo_version(repo)
    if backend_source(repo) is None:
        print("missing cxu web-backend binary (build plugins/cxu first)")
        return None
    src = os.path.join(repo, "plugins/cxu")
    plugdir = os.path.join(cfg, "plugins/cxu")
    os.makedirs(os.path.join(plugdir, "web/assets"), exist_ok=True)
    for part in ["server", "tui", "frontend", "cxu", "web-backend"]:
        shutil.copy(os.path.join(src, part), os.path.join(plugdir, part))
        os.chmod(os.path.join(plugdir, part), 0o755)
    shutil.copy(os.path.join(src, "web/assets/index.html"),
                os.path.join(plugdir, "web/assets/index.html"))
    locales = os.path.join(src, "locales")
    if os.path.isdir(locales):
        shutil.copytree(locales, os.path.join(plugdir, "locales"),
                        dirs_exist_ok=True)
    with open(os.path.join(plugdir, "VERSION"), "w") as f:
        f.write(version + "\n")
    with open(os.path.join(plugdir, "manifest.json"), "w") as f:
        json.dump({"name": "cxu", "version": version,
                   "platform": "linux-x64",
                   "server": "server", "tui": "tui"}, f)
    return plugdir
