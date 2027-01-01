#!/usr/bin/env python3
"""cxu-web list-endpoint latency (user 2026-12-31: backend
link is slow loading lists). Seeds an isolated HOME with a
30k-line cxu-requests.jsonl (plus a 10k-line .1 rotation),
20 relay providers, starts the real serve, and times each
list endpoint p50/p95 over repeated local requests.

Usage: python3 bench/cxu_web_perf_check.py <opencode> [rounds]
"""
import json, os, shutil, socket, statistics, subprocess, sys
import tempfile, time, urllib.request, urllib.error

ENTRIES = 30000
ROTATED = 10000

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cxu_web_harness import spawn_backend, stop_backend

def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]; s.close(); return port

def main():
    binary = os.path.abspath(sys.argv[1])
    rounds = int(sys.argv[2]) if len(sys.argv) > 2 else 7
    repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    asset = os.path.join(repo, "plugins/cxu/web/assets/index.html")
    cache = os.path.expanduser("~/.cache/cxu-perf")
    os.makedirs(cache, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="cxu-perf-", dir=cache)
    home = os.path.join(tmp, "home")
    cfg = os.path.join(home, ".config/opencode")
    dest = os.path.join(cfg, "plugins/cxu/web/assets")
    os.makedirs(dest)
    proj = os.path.join(tmp, "proj"); os.makedirs(proj)
    if os.path.exists(asset):
        shutil.copy(asset, os.path.join(dest, "index.html"))
    port = free_port()
    token = "0123456789abcdef0123456789abcdef01234567"
    with open(os.path.join(cfg, "cxu-web.json"), "w") as f:
        json.dump({"enabled": True, "port": port, "token": token}, f)
    providers = []
    for i in range(20):
        providers.append({
            "id": f"relay{i}", "name": f"relay{i}",
            "kind": "responsesRelay",
            "baseUrl": "https://example.invalid/v1",
            "defaultModel": f"model-{i}-0",
            "nativeModels": [f"model-{i}-{j}" for j in range(8)],
            "modelAliases": [],
            "groups": [{"id": "default", "name": "default",
                        "kind": "text", "status": "enabled",
                        "groupRatio": 1, "keys": ["sk-seeded"],
                        "models": [f"model-{i}-{j}" for j in range(8)],
                        "responseProtocol": "openai"}],
            "createdAt": 1, "updatedAt": 1})
    with open(os.path.join(cfg, "cxu.json"), "w") as f:
        json.dump({"providers": providers}, f)
    with open(os.path.join(cfg, "token-prices.json"), "w") as f:
        json.dump({"models": {
            f"relay{i}/default/model-{i}-0": {
                "currency": "USD", "source": "manual", "input": 2,
                "output": 8, "cacheRead": 0.2, "cacheWrite": 0.4}
            for i in range(20)}}, f)
    now_ms = int(time.time() * 1000)
    def write_log(path, count, start):
        with open(path, "w") as f:
            for n in range(count):
                i = start + n
                at = now_ms - (i % (30 * 24 * 3600)) * 1000
                f.write(json.dumps({
                    "at": at, "provider": f"relay{i % 20}",
                    "group": "default",
                    "model": f"model-{i % 20}-{i % 8}",
                    "status": 200 if i % 17 else 500,
                    "ms": 30000 + i % 40000,
                    "inputTokens": 100000, "cachedInputTokens": 98000,
                    "cacheWriteInputTokens": 500,
                    "outputTokens": 800, "costUsd": 0.0}) + "\n")
    write_log(os.path.join(cfg, "cxu-requests.jsonl.1"), ROTATED, 0)
    write_log(os.path.join(cfg, "cxu-requests.jsonl"), ENTRIES, ROTATED)
    env = dict(os.environ, HOME=home,
               OPENCODE_SERVER_PASSWORD="perf-pass",
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    # web-backend back end (0.1.253: core only proxies /api/*;
    # serve alone answers 401) -- spawn like /cxu-web on does.
    backend_proc = spawn_backend(repo, cfg, env, port, proj)
    if backend_proc is None:
        return 1
    proc = subprocess.Popen([binary, "serve", "--port", str(port)],
                            cwd=proj, env=env,
                            stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    try:
        for _ in range(80):
            try:
                urllib.request.urlopen(
                    f"http://127.0.0.1:{port}/cxu-web", timeout=2)
                break
            except urllib.error.HTTPError:
                break
            except Exception:
                time.sleep(0.5)
        else:
            print("serve did not come up"); return 1
        endpoints = [
            "/api/gateway/requests?limit=50",
            "/api/gateway/overview?days=30",
            "/api/gateway/by?dimension=provider&days=30",
            "/api/gateway/by-status?days=30",
            "/api/gateway/health?days=7",
            "/api/gateway/performance?dimension=model&days=30",
            "/api/gateway/tokens/summary",
            "/api/gateway/tokens/daily?days=30",
            "/api/gateway/tokens/by?dimension=provider&days=30",
            "/api/gateway/analytics?mode=overview",
            "/api/gateway/analytics?mode=daily",
            "/api/gateway/analytics?mode=dimension&dimension=model",
            "/api/providers",
            "/api/codex/relays",
            "/api/codex/relay-settings",
            "/api/usage/summary?days=7",
            "/api/usage/ledger?limit=80",
        ]
        def timed(path):
            req = urllib.request.Request(
                f"http://127.0.0.1:{port}{path}",
                headers={"x-codex-ui-token": token})
            t0 = time.perf_counter()
            with urllib.request.urlopen(req, timeout=20) as r:
                body = r.read()
            return (time.perf_counter() - t0) * 1000, len(body)
        print(f"entries={ENTRIES}+{ROTATED} rounds={rounds}", flush=True)
        worst = 0
        for path in endpoints:
            try:
                timed(path)  # warm
                samples = [timed(path) for _ in range(rounds)]
            except Exception as e:
                print(f"{path:58s} ERROR {e}")
                continue
            ms = sorted(s for s, _ in samples)
            p50 = statistics.median(ms)
            p95 = ms[min(len(ms) - 1, int(len(ms) * 0.95))]
            worst = max(worst, p50)
            print(f"{path:58s} p50={p50:8.1f}ms p95={p95:8.1f}ms "
                  f"bytes={samples[0][1]}", flush=True)
        print(f"worst p50={worst:.1f}ms")
        return 0
    finally:
        proc.terminate()
        stop_backend(backend_proc)
        try:
            proc.wait(timeout=5)
        except Exception:
            proc.kill()

if __name__ == "__main__":
    sys.exit(main())
