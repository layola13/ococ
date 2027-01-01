#!/usr/bin/env python3
"""cxu-web SSH workspace check (section 8): directory/file/git
over the copied front-end /api/ssh/* contracts, driven against
the plugin web-backend process with a mock ssh (records argv,
executes the remote script against a temp tree). No Chromium,
no network: 127.0.0.1 only.

Usage: python3 bench/cxu_web_ssh_check.py <web-backend>
Build the binary with plugins/cxu/build.sh first.
"""
import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

SECRET = "ssh-check-secret-0123456789"


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    binary = os.path.abspath(sys.argv[1])
    root = tempfile.mkdtemp(prefix="cxu-ssh-check-")
    remote = os.path.join(root, "remote")
    home = os.path.join(root, "home")
    config = os.path.join(root, "config")
    os.makedirs(os.path.join(remote, "sub"))
    os.makedirs(home)
    os.makedirs(os.path.join(config, "opencode"))
    with open(os.path.join(remote, "a.txt"), "w") as f:
        f.write("hello remote\n")
    subprocess.run(
        "git init -q . && git config user.email t@t && "
        "git config user.name t && git add a.txt && "
        "git commit -qm init && echo change >> a.txt && "
        "echo new > untracked.txt",
        shell=True, cwd=remote, check=True)
    argv_log = os.path.join(root, "argv.log")
    mock_ssh = os.path.join(root, "mock-ssh")
    with open(mock_ssh, "w") as f:
        f.write(
            "#!/bin/sh\n"
            f"printf '%s\\n' \"$@\" >> {argv_log}\n"
            "for last; do :; done\n"
            "exec sh -c \"$last\"\n")
    os.chmod(mock_ssh, 0o755)
    ssh_config = os.path.join(root, "ssh_config")
    with open(ssh_config, "w") as f:
        f.write("Host mockhost\n  HostName 192.0.2.10\n"
                "  User alice\n  Port 2222\n"
                "  IdentityFile ~/.ssh/id_secret_test\n")
    with open(os.path.join(config, "opencode", "cxu-web.json"), "w") as f:
        json.dump({"enabled": True,
                   "token": "ssh-check-token-0123456789"}, f)
    env = dict(os.environ)
    env.update({
        "XDG_CONFIG_HOME": config,
        "HOME": home,
        "PLUGIN_WEB_SECRET": SECRET,
        "CXU_WEB_SSH_BIN": mock_ssh,
        "CXU_WEB_SSH_CONFIG": ssh_config,
    })
    proc = subprocess.Popen([binary], env=env,
                            stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL)
    checks = []

    def check(name, cond):
        checks.append((name, bool(cond)))
        print(("ok  " if cond else "FAIL"), name)

    try:
        registry = os.path.join(config, "opencode", "plugin-web",
                                "cxu.json")
        port = None
        for _ in range(100):
            if os.path.exists(registry):
                port = json.load(open(registry))["upstreamPort"]
                if port:
                    break
            time.sleep(0.1)
        assert port, "web-backend did not register"

        def call(method, path, body=None, secret=True):
            req = urllib.request.Request(
                f"http://127.0.0.1:{port}{path}", method=method,
                data=json.dumps(body).encode() if body is not None else None,
                headers={"Content-Type": "application/json",
                         **({"x-plugin-web-secret": SECRET}
                            if secret else {})})
            try:
                with urllib.request.urlopen(req, timeout=30) as r:
                    return r.status, json.loads(r.read() or b"{}")
            except urllib.error.HTTPError as e:
                return e.code, json.loads(e.read() or b"{}")

        cmd = "ssh alice@mockhost"
        status, _ = call("POST", "/api/ssh/list-directory",
                         {"command": cmd, "path": remote},
                         secret=False)
        check("no registration secret -> 403", status == 403)
        status, body = call("POST", "/api/ssh/list-directory",
                            {"command": cmd, "path": remote})
        names = [e["fileName"] for e in body.get("entries", [])]
        check("list-directory entries", status == 200
              and "a.txt" in names and "sub" in names)
        status, body = call("POST", "/api/ssh/read-file",
                            {"command": cmd,
                             "path": os.path.join(remote, "a.txt")})
        check("read-file base64", status == 200 and base64.b64decode(
            body["dataBase64"]).decode().startswith("hello remote\n"))
        status, _ = call("POST", "/api/ssh/write-file",
                         {"command": cmd,
                          "path": os.path.join(remote, "b.txt"),
                          "dataBase64": base64.b64encode(
                              b"written remotely\n").decode()})
        check("write-file lands", status == 200 and open(
            os.path.join(remote, "b.txt")).read()
            == "written remotely\n")
        status, body = call("POST", "/api/ssh/preflight",
                            {"command": cmd, "path": remote})
        check("preflight ready", status == 200
              and body["data"]["ready"] is True
              and body["data"]["connected"] is True)
        status, body = call("GET", "/api/ssh/config-hosts")
        check("config-hosts without identity",
              status == 200
              and body["data"][0]["alias"] == "mockhost"
              and "id_secret_test" not in json.dumps(body))
        status, body = call("POST", "/api/workspace/git",
                            {"method": "ui/git/status",
                             "params": {
                                 "cwd": remote,
                                 "workspace": {"type": "ssh",
                                               "command": cmd,
                                               "cwd": remote}}})
        check("ssh git status", status == 200
              and body["data"]["isRepository"] is True
              and any(e["path"] == "untracked.txt"
                      for e in body["data"]["entries"]))
        status, body = call("POST", "/api/ssh/list-directory",
                            {"command": "ssh -oProxyCommand=id "
                                        "alice@mockhost",
                             "path": remote})
        check("ProxyCommand rejected", status == 400)
        log = open(argv_log).read()
        check("BatchMode forced, identity never dialed",
              "BatchMode=yes" in log
              and "id_secret_test" not in log)
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
        shutil.rmtree(root, ignore_errors=True)
    failed = [name for name, ok in checks if not ok]
    print(f"{len(checks) - len(failed)}/{len(checks)} checks passed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
