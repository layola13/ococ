#!/usr/bin/env python3
"""cxu-web Explorer whole-workspace search live check
(section 7: name + content search, .gitignore rules,
click-to-open target, confined to the working directory,
bounded results).

Real serve + real cxu web-backend plugin process over
HTTP (no Chromium in this section): isolated HOME with the
cxu package installed (front-end asset + web-backend),
fixture workspace with ignored/hidden/binary/outside
files, then POST /api/workspace/search through the serve
proxy exactly like the Explorer front-end, plus the
read-file open of a content hit's path.

Usage: python3 bench/cxu_web_search_check.py <opencode>
"""
import base64, json, os, shutil, socket, subprocess, sys, tempfile, time
import urllib.request, urllib.error

def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]; s.close(); return port

def post(port, path, body, token=None):
    req = urllib.request.Request(
        f"http://127.0.0.1:{port}{path}",
        data=json.dumps(body).encode(), method="POST",
        headers={"content-type": "application/json",
                 **({"x-codex-ui-token": token} if token else {})})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.loads(r.read().decode() or "{}")
    except urllib.error.HTTPError as e:
        text = e.read().decode(errors="replace")
        try:
            return e.code, json.loads(text or "{}")
        except Exception:
            return e.code, {"raw": text[:500]}

def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    mode = "wb" if isinstance(text, bytes) else "w"
    with open(path, mode) as f:
        f.write(text)

def main():
    binary = os.path.abspath(sys.argv[1])
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    asset = os.path.join(repo, "plugins/cxu/web/assets/index.html")
    if not os.path.exists(asset):
        print("missing cxu web asset", asset); return 1
    tmp = tempfile.mkdtemp(prefix="cxu-search-")
    home = os.path.join(tmp, "home")
    proj = os.path.join(tmp, "proj")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest); os.makedirs(proj)
    shutil.copy(asset, os.path.join(dest, "index.html"))
    backend = os.path.join(repo, "plugins/cxu/web-backend")
    if not os.path.exists(backend):
        subprocess.run(["bash", "plugins/cxu/build.sh"], cwd=repo,
                       check=False)
    if not os.path.exists(backend):
        print("missing cxu web-backend binary (build plugins/cxu first)")
        return 1
    shutil.copy(backend, os.path.join(cfg, "plugins/cxu/web-backend"))
    os.chmod(os.path.join(cfg, "plugins/cxu/web-backend"), 0o755)

    # fixture workspace
    write(os.path.join(proj, ".gitignore"),
          "ignored/\n*.log\nbuild/*\n!build/keep.txt\n")
    write(os.path.join(proj, "src/main.ml"),
          "let needle = 1\nsecond NEEDLE line\n")
    write(os.path.join(proj, "docs/needle-guide.md"), "guide\n")
    write(os.path.join(proj, "ignored/secret.txt"), "needle secret\n")
    write(os.path.join(proj, "debug.log"), "needle log\n")
    write(os.path.join(proj, "build/keep.txt"), "needle keep\n")
    write(os.path.join(proj, "build/drop.txt"), "needle drop\n")
    write(os.path.join(proj, ".hidden.txt"), "needle hidden\n")
    write(os.path.join(proj, "binary.bin"), b"a\0needle binary\n")
    write(os.path.join(tmp, "outside.txt"), "needle outside\n")
    try:
        os.symlink(os.path.join(tmp, "outside.txt"),
                   os.path.join(proj, "link-out.txt"))
    except OSError:
        pass
    for i in range(300):
        write(os.path.join(proj, f"many/f{i:03d}.txt"), "needle many\n")

    port = free_port(); token = "search-check-token-123456"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    env = dict(os.environ, HOME=home, OPENCODE_SERVER_PASSWORD="search-check-pw",
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    benv = dict(env, PLUGIN_WEB_HOST_PORT=str(port),
                PLUGIN_WEB_PARENT_PID=str(os.getpid()))
    backend_proc = subprocess.Popen(
        [os.path.join(cfg, "plugins/cxu/web-backend")],
        cwd=proj, env=benv,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    proc = subprocess.Popen([binary, "serve", "--port", str(port)],
                            cwd=proj, env=env,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        for _ in range(60):
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{port}/cxu-web",
                                       timeout=2)
                break
            except urllib.error.HTTPError:
                break
            except Exception:
                time.sleep(0.5)
        else:
            print("serve did not come up"); return 1

        # loopback is trusted by design (local no-password
        # entry, same gate as read-file); the credential
        # gate applies to non-loopback traffic in the core
        # proxy and cannot be exercised from 127.0.0.1 here.
        status, _ = post(port, "/api/workspace/search",
                         {"cwd": proj, "query": "needle", "limit": 1})
        unauth_ok = status == 200
        print("loopback trusted (existing gate):", status)

        t0 = time.time()
        status, body = post(port, "/api/workspace/search",
                            {"cwd": proj, "query": "needle", "limit": 500},
                            token)
        elapsed = time.time() - t0
        data = body.get("data") or {}
        results = data.get("results") or []
        rels = [r.get("relativePath") for r in results]
        kinds = {(r.get("relativePath"), r.get("kind")) for r in results}
        print(f"search: status={status} results={len(results)} "
              f"truncated={data.get('truncated')} "
              f"scanned={data.get('scannedFiles')} "
              f"elapsedMs={data.get('elapsedMs')} wall={elapsed:.2f}s")
        main_hits = [r for r in results
                     if r.get("relativePath") == "src/main.ml"
                     and r.get("kind") == "content"]
        checks = {
            "status 200": status == 200,
            "name hit": ("docs/needle-guide.md", "name") in kinds,
            "content hit line/col": any(
                r.get("line") == 1 and r.get("column") == 5
                and "needle" in (r.get("preview") or "")
                for r in main_hits),
            "content second line": any(r.get("line") == 2
                                       for r in main_hits),
            "negation keep": "build/keep.txt" in rels,
            "ignored dir excluded": "ignored/secret.txt" not in rels,
            "ignored log excluded": "debug.log" not in rels,
            "ignored drop excluded": "build/drop.txt" not in rels,
            "hidden excluded": ".hidden.txt" not in rels,
            "binary excluded": "binary.bin" not in rels,
            "outside symlink excluded": "link-out.txt" not in rels,
            "all hits under 500": len(results) == 304,
            "not truncated under 500": data.get("truncated") is False,
        }
        # default limit bounds the page and flags truncation
        status_b, body_b = post(port, "/api/workspace/search",
                                {"cwd": proj, "query": "needle"}, token)
        data_b = body_b.get("data") or {}
        checks["bounded at default limit"] = (
            status_b == 200 and len(data_b.get("results") or []) == 200)
        checks["truncated flagged"] = data_b.get("truncated") is True
        # click-to-open chain: read the content hit's path back
        if main_hits:
            status2, body2 = post(port, "/api/workspace/read-file",
                                  {"path": main_hits[0]["path"]}, token)
            encoded = (body2.get("data") or {}).get("dataBase64") or ""
            text = base64.b64decode(encoded).decode(errors="replace")
            checks["open hit path"] = status2 == 200 and "needle" in text
        else:
            checks["open hit path"] = False
        # includeHidden flips the dotfile in
        status3, body3 = post(
            port, "/api/workspace/search",
            {"cwd": proj, "query": "hidden", "includeHidden": True}, token)
        rels3 = [r.get("relativePath")
                 for r in (body3.get("data") or {}).get("results") or []]
        checks["includeHidden"] = status3 == 200 and ".hidden.txt" in rels3
        # bad requests are explicit errors, not empty success
        status4, _ = post(port, "/api/workspace/search",
                          {"cwd": proj, "query": "  "}, token)
        checks["empty query 400"] = status4 == 400
        status5, _ = post(port, "/api/workspace/search",
                          {"query": "needle"}, token)
        checks["missing cwd 400"] = status5 == 400

        failed = [k for k, v in checks.items() if not v]
        for k, v in checks.items():
            print(("ok  " if v else "FAIL"), k)
        ok = unauth_ok and not failed
        print("SEARCH OK (serve live, no chromium)" if ok else "SEARCH FAIL")
        return 0 if ok else 1
    finally:
        proc.terminate(); backend_proc.terminate()
        for p in (proc, backend_proc):
            try: p.wait(timeout=5)
            except Exception: p.kill()

if __name__ == "__main__":
    sys.exit(main())
