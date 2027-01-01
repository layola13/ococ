#!/usr/bin/env python3
"""Cherry 2.7 section 9 probe (mock 127.0.0.1 only).

A. Persistent variant expanded to Responses models declaring
   `disabled` effort (#74258): selecting #persistent must reach the
   wire as reasoning.effort="disabled", survive a process restart
   (--continue, no -m), and switching to #high must take effect and
   likewise persist.
B. Multiple named LiteLLM gateways (#75096, litellm_gateways always
   on in 2.7; a leftover experimental.litellm_gateways=false is
   ignored): providers.<id> with canonical="litellm" each discover
   their own catalog from their own baseURL with their own key, and
   staging/coder vs production/coder route to different gateways.

Usage: cherry27_9_check.py <occ-binary> [persistent|litellm|all]
"""
import json, os, subprocess, sys, tempfile, threading
from http.server import BaseHTTPRequestHandler, HTTPServer

REQS = []  # (method, path, auth, body_dict_or_None)
LOCK = threading.Lock()

def responses_sse(text):
    events = [
        {"type": "response.output_item.added", "output_index": 0,
         "item": {"type": "message", "id": "msg_1", "role": "assistant",
                  "content": []}},
        {"type": "response.output_text.delta", "item_id": "msg_1",
         "delta": text},
        {"type": "response.output_item.done", "output_index": 0,
         "item": {"type": "message", "id": "msg_1", "role": "assistant",
                  "content": [{"type": "output_text", "text": text}]}},
        {"type": "response.completed",
         "response": {"id": "resp_1", "output": [],
                      "usage": {"input_tokens": 3, "output_tokens": 2,
                                "total_tokens": 5}}},
    ]
    return "".join("data: " + json.dumps(e) + "\n\n" for e in events).encode()

def chat_sse(text):
    def chunk(delta, finish=None):
        return ("data: " + json.dumps({
            "id": "c1", "object": "chat.completion.chunk", "created": 1,
            "model": "coder",
            "choices": [{"index": 0, "delta": delta,
                         "finish_reason": finish}]}) + "\n\n").encode()
    return (chunk({"role": "assistant", "content": text})
            + chunk({}, "stop") + b"data: [DONE]\n\n")

class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, body, ctype="application/json"):
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        with LOCK:
            REQS.append(("GET", self.path,
                         self.headers.get("Authorization"), None))
        if self.path.endswith("/v1/model/info"):
            gw = self.path.split("/")[1]
            body = json.dumps({"data": [{
                "model_name": "coder",
                "litellm_params": {"model": "openai/coder"},
                "model_info": {
                    "mode": "chat", "max_input_tokens": 200000,
                    "max_output_tokens": 32000,
                    "supports_function_calling": True,
                    "supports_vision": False, "supports_pdf_input": False,
                    "supports_reasoning": True,
                    "reasoning_effort_levels": ["low", "high"],
                    "default_reasoning_effort": "low",
                }}]}).encode()
            self._send(body)
        elif self.path.endswith("/v1/models"):
            self._send(b'{"object":"list","data":[{"id":"coder",'
                       b'"object":"model"}]}')
        else:
            self._send(b'{"object":"list","data":[]}')

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        try:
            body = json.loads(raw.decode("utf-8", "replace"))
        except Exception:
            body = {"_raw": raw.decode("utf-8", "replace")}
        with LOCK:
            REQS.append(("POST", self.path,
                         self.headers.get("Authorization"), body))
        text = json.dumps(body)
        if "Reply with only the title" in text:
            answer = "Probe title"
        else:
            answer = "ANSWER"
        if self.path.endswith("/responses"):
            self._send(responses_sse(answer), "text/event-stream")
        else:
            self._send(chat_sse(answer), "text/event-stream")

def main():
    occ = os.path.abspath(sys.argv[1])
    only = sys.argv[2] if len(sys.argv) > 2 else "all"
    server = HTTPServer(("127.0.0.1", 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix="cherry27-9-")
    home = os.path.join(scratch, "home")
    proj = os.path.join(scratch, "proj")
    cfgdir = os.path.join(home, ".config", "opencode")
    os.makedirs(cfgdir)
    os.makedirs(proj)
    base = f"http://127.0.0.1:{port}"
    config = {
        "model": "acme/resp-1",
        "experimental": {"litellm_gateways": False},
        "providers": {
            "acme": {
                "name": "Acme",
                "package": "@opencode/ai/providers/openai-compatible/responses",
                "settings": {"baseURL": base + "/v1", "apiKey": "test-acme"},
                "models": {"resp-1": {
                    "name": "Resp 1",
                    "capabilities": {
                        "tools": True, "input": ["text"], "output": ["text"],
                        "reasoning": {"supported": True,
                                      "effort": ["low", "high", "max",
                                                 "disabled"]}},
                    "limit": {"context": 200000, "output": 32000}}},
            },
            "staging": {
                "canonical": "litellm", "name": "Staging",
                "settings": {"baseURL": base + "/staging",
                             "apiKey": "key-staging"}},
            "production": {
                "canonical": "litellm", "name": "Production",
                "settings": {"baseURL": base + "/production",
                             "apiKey": "key-production"}},
        },
        "permission": {"shell": "allow", "bash": "allow"},
    }
    with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
        json.dump(config, f)
    env = dict(os.environ, HOME=home, TERM="xterm-256color")
    for key in list(env):
        if key.startswith(("OPENCODE_", "LITELLM_")):
            del env[key]
    failures = []

    def run(args, label):
        proc = subprocess.run([occ] + args, cwd=proj, env=env,
                              capture_output=True, text=True, timeout=120)
        out = (proc.stdout + proc.stderr).strip()
        print(f"[{label}] exit={proc.returncode} out={out[-300:]!r}")
        return proc

    def posts(path_suffix):
        with LOCK:
            return [(p, a, b) for (m, p, a, b) in REQS
                    if m == "POST" and p.endswith(path_suffix)
                    and "Reply with only the title" not in json.dumps(b)]

    if only in ("all", "persistent"):
        run(["run", "--standalone", "-m", "acme/resp-1#persistent",
             "hi one"], "persistent select")
        run(["run", "--standalone", "--continue", "hi two"],
            "restart keep persistent")
        run(["run", "--standalone", "--continue", "-m", "acme/resp-1#high",
             "hi three"], "switch high")
        run(["run", "--standalone", "--continue", "hi four"],
            "restart keep high")
        efforts = []
        for _p, _a, b in posts("/responses"):
            efforts.append((b.get("reasoning") or {}).get("effort"))
        print("responses efforts:", efforts)
        if efforts != ["disabled", "disabled", "high", "high"]:
            failures.append(
                f"persistent/high wire+restart efforts {efforts} "
                "!= [disabled, disabled, high, high]")

    if only in ("all", "litellm"):
        # The models command does not wait for background discovery
        # (by design, like the built-in gateway); separate catalogs
        # are proven by discovery + routing below.
        run(["models", "--standalone"], "models list (no discovery wait)")
        run(["run", "--standalone", "-m", "staging/coder", "hi staging"],
            "staging run")
        run(["run", "--standalone", "-m", "production/coder",
             "hi production"], "production run")
        chat = posts("/chat/completions")
        routes = [(p, a) for (p, a, _b) in chat]
        print("litellm chat routes:", routes)
        if ("/staging/v1/chat/completions", "Bearer key-staging") \
                not in routes:
            failures.append("staging/coder did not route to staging "
                            "gateway with its own key")
        if ("/production/v1/chat/completions", "Bearer key-production") \
                not in routes:
            failures.append("production/coder did not route to "
                            "production gateway with its own key")
        with LOCK:
            infos = [(p, a) for (m, p, a, _b) in REQS
                     if m == "GET" and p.endswith("/v1/model/info")]
        print("litellm discovery:", infos)
        if ("/staging/v1/model/info", "Bearer key-staging") not in infos:
            failures.append("staging discovery missing/wrong key")
        if ("/production/v1/model/info", "Bearer key-production") \
                not in infos:
            failures.append("production discovery missing/wrong key")

    server.shutdown()
    if failures:
        print("CHERRY27-9 CHECK FAIL:", "; ".join(failures))
        sys.exit(1)
    print("CHERRY27-9 CHECK OK")

if __name__ == "__main__":
    main()
