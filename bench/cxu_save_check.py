#!/usr/bin/env python3
"""cxu save mode real-flow check (user 2026-12-29).

Isolated HOME + local mock OpenAI-compatible provider with an
expensive chat model and cheap summary models. Drives the real
TUI in a pty with the cxu plugin installed:
  chat on expensive -> /cxu-save on mock/custom-cheap (hand-typed
  custom model, NOT in config models; probe-gated) -> chat still
  expensive -> /compact summary request hits custom-cheap and the
  divider names it -> panel custom entry mock/cheap -> off ->
  /compact back to expensive -> new session status off ->
  wrong model name probe fails with the upstream error verbatim
  and refuses to enable.
Build main (dune build bin/main.exe) and the cxu plugin first;
CXU_BUILD points at the plugin build dir (server/tui/frontend/cxu).
"""
import fcntl, json, os, pty, re, select, shutil, struct, subprocess
import sys, tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
CXU_BUILD = os.environ.get("CXU_BUILD", "/tmp/cxu-save-build")
KNOWN = {"expensive", "cheap", "custom-cheap"}
requests = []  # (model, is_summary_template, last_user)
tool_names = []  # parallel to requests: wire tool names per request
failures = []


def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label
          + ((" :: " + str(detail)) if detail and not cond else ""))
    if not cond:
        failures.append(label)
    sys.stdout.flush()


class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        body = json.dumps({"object": "list", "data": [
            {"id": m, "object": "model"} for m in sorted(KNOWN)]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        try:
            req = json.loads(raw)
        except Exception:
            req = {}
        model = req.get("model", "")
        msgs = req.get("messages", [])
        text = json.dumps(msgs)
        is_summary = "## Objective" in text and "summary" in text.lower()
        requests.append((model, is_summary, text[-200:]))
        # tool-gated upstreams refuse plain chat ("only coding
        # agent clients with tool calling"): probe + summary
        # must carry agent-shape tools on the wire
        tool_names.append([
            ((t.get("function") or {}).get("name") or t.get("name"))
            for t in (req.get("tools") or []) if isinstance(t, dict)])
        if model not in KNOWN:
            body = json.dumps({"error": {
                "message": f"model {model} not found upstream-err-42",
                "type": "invalid_request_error"}}).encode()
            self.send_response(404)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        reply = ("## Objective\n- save check\n\n## Next Move\n1. continue"
                 if is_summary else "hello from mock")
        def chunk(delta, finish=None):
            return ("data: " + json.dumps({
                "id": "chatcmpl-1", "object": "chat.completion.chunk",
                "created": 1, "model": model,
                "choices": [{"index": 0, "delta": delta,
                             "finish_reason": finish}]}) + "\n\n")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        self.wfile.write(chunk({"role": "assistant", "content": reply}).encode())
        self.wfile.write(chunk({}, "stop").encode())
        self.wfile.write(b"data: [DONE]\n\n")


def main():
    server = HTTPServer(("127.0.0.1", 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    home = tempfile.mkdtemp(prefix="cxu-save-home-")
    proj = tempfile.mkdtemp(prefix="cxu-save-proj-")
    cfgdir = os.path.join(home, ".config", "opencode")
    plugdir = os.path.join(cfgdir, "plugin", "cxu")
    os.makedirs(plugdir)
    for part in ["server", "tui", "frontend", "cxu"]:
        shutil.copy(os.path.join(CXU_BUILD, part), os.path.join(plugdir, part))
        os.chmod(os.path.join(plugdir, part), 0o755)
    locales = os.path.join(ROOT, "plugins/cxu/locales")
    if os.path.isdir(locales):
        shutil.copytree(locales, os.path.join(plugdir, "locales"))
    models = {name: {"name": name, "limit": {"context": 200000, "output": 32000},
                     "cost": {"input": 1.0, "output": 2.0}}
              for name in ["expensive", "cheap"]}
    with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
        json.dump({"model": "mock/expensive",
                   "provider": {"mock": {
                       "npm": "@ai-sdk/openai-compatible", "name": "Mock",
                       "options": {"baseURL": f"http://127.0.0.1:{port}/v1",
                                   "apiKey": "test"},
                       "models": models}},
                   "permission": {"shell": "allow", "bash": "allow"}}, f)
    subprocess.run(["git", "init", "-q", proj], check=False)
    env = dict(os.environ, HOME=home, TERM="xterm-256color",
               OPENCODE_CONFIG_DIR=cfgdir,
               XDG_CONFIG_HOME=os.path.join(home, ".config"),
               XDG_DATA_HOME=os.path.join(home, ".local", "share"),
               XDG_CACHE_HOME=os.path.join(home, ".cache"),
               XDG_STATE_HOME=os.path.join(home, ".local", "state"))
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
    proc = subprocess.Popen([MAIN], cwd=proj, env=env, stdin=slave,
                            stdout=slave, stderr=slave, close_fds=True)
    os.close(slave)
    screen = b""

    def pump(seconds):
        nonlocal screen
        end = time.time() + seconds
        while time.time() < end:
            r, _, _ = select.select([master], [], [], 0.2)
            if r:
                try:
                    chunk = os.read(master, 65536)
                except OSError:
                    break
                if not chunk:
                    break
                screen += chunk

    def plain():
        text = screen.decode("utf-8", "replace")
        text = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", text)
        text = re.sub(r"\x1b\][^\x07]*\x07", "", text)
        return text

    def wait_for(needle, timeout=60):
        start = len(plain())
        end = time.time() + timeout
        while time.time() < end:
            if needle in plain()[max(0, start - 2000):]:
                return True
            pump(0.5)
        return needle in plain()

    def send(text):
        os.write(master, text.encode())

    def send_slash(text):
        # realistic typing: head first (popup), then args, one
        # Enter submits; a single paste + Enter would let the
        # autocomplete select eat the args
        head, _, rest = text.partition(" ")
        send(head)
        pump(1.5)
        if rest:
            send(" " + rest)
            pump(1.0)
            send("\r")
        else:
            # bare command: Enter selects/inserts, Enter submits
            send("\r")
            pump(1.0)
            send("\r")

    def summary_models():
        return [m for m, s, _ in requests if s]

    def chat_models():
        return [m for m, s, _ in requests if not s]

    try:
        pump(6)
        send("hello one\r")
        check("chat reply", wait_for("hello from mock", 25))
        check("chat on expensive", chat_models()[-1:] == ["expensive"], requests)
        pump(8)  # lazy plugin load lands

        # hand-typed custom model (not in config models), probe-gated
        send_slash("/cxu-save on mock/custom-cheap")
        check("custom enable toast", wait_for("cxu save: on", 25), plain()[-800:])
        check("probe hit custom-cheap",
              any(m == "custom-cheap" for m, _, _ in requests), requests)
        check("probe carries agent-shape tools",
              any(m == "custom-cheap" and not s and names
                  for (m, s, _), names in zip(requests, tool_names)),
              tool_names)
        pump(2)
        check("$ indicator", "$" in plain()[-4000:])

        send("hello two\r")
        pump(4)
        check("chat still expensive", chat_models()[-1:] == ["expensive"], requests)

        send("/compact\r")
        check("divider names cheap model",
              wait_for("$ mock/custom-cheap", 25), plain()[-800:])
        # divider paints before the summary request lands; poll for it
        deadline = time.time() + 25
        while time.time() < deadline and summary_models()[-1:] != ["custom-cheap"]:
            pump(0.5)
        check("summary request on custom-cheap",
              summary_models()[-1:] == ["custom-cheap"], requests)
        check("summary carries agent-shape tools",
              any(s and names
                  for (_, s, _), names in zip(requests, tool_names)),
              tool_names)

        # panel: list first (catalog/config models + custom row),
        # explicit status rows, Turn off always visible
        send_slash("/cxu-save off")
        check("off toast", wait_for("cxu save: off", 15))
        send("hello three\r")
        pump(4)
        send_slash("/cxu-save")
        check("panel explicit status off",
              wait_for("Status: off", 25), plain()[-800:])
        check("panel limit status row", "call limit off" in plain()[-4000:])
        check("turn off row visible while off",
              "Turn off save mode" in plain()[-4000:])
        send("\r")  # Choose model preselected (status rows not first)
        check("model list opens", wait_for("choose model", 15), plain()[-800:])
        check("custom row in list", "Custom provider/model" in plain()[-6000:])
        check("config model in list", "mock/cheap" in plain()[-6000:])
        send("cheap")  # filter search
        pump(2)
        check("filter keeps mock/cheap", "mock/cheap" in plain()[-4000:])
        # select first match below custom row
        send("\x1b[B")
        pump(1)
        send("\r")
        check("test & enable action", wait_for("Test & enable", 15), plain()[-800:])
        send("\r")
        check("panel enable toast", wait_for("cxu save: on", 25), plain()[-800:])
        check("probe hit cheap", any(m == "cheap" for m, _, _ in requests), requests)
        # reopen: status on + model, Turn off visible, turn off in panel
        send_slash("/cxu-save")
        check("panel explicit status on",
              wait_for("Status: on", 25), plain()[-800:])
        check("status names model", "mock/cheap" in plain()[-4000:])
        check("turn off row visible while on",
              "Turn off save mode" in plain()[-4000:])
        send("\x1b[B\x1b[B")  # choose,test -> turn off
        pump(1)
        send("\r")
        check("panel turn off toast", wait_for("cxu save: off", 15), plain()[-800:])
        send_slash("/cxu-save status")
        check("status off after panel turn off",
              wait_for("cxu save: off", 15), plain()[-800:])
        # re-enable for the compact-back check below
        send_slash("/cxu-save on mock/cheap")
        check("re-enable toast", wait_for("cxu save: on", 25), plain()[-800:])

        send_slash("/cxu-save off")
        check("off again", wait_for("cxu save: off", 15))
        send("hello four\r")
        pump(4)
        send("/compact\r")
        pump(6)
        check("summary back to expensive",
              summary_models()[-1:] == ["expensive"], requests)

        # new session defaults off
        send("/new\r")
        pump(3)
        send_slash("/cxu-save status")
        check("new session status off", wait_for("cxu save: off", 15), plain()[-800:])

        # wrong model name: probe fails verbatim, refuses to enable
        send_slash("/cxu-save on mock/nope-42")
        check("wrong model refused", wait_for("not enabled", 25), plain()[-1000:])
        check("upstream error verbatim", "upstream-err-42" in plain(), plain()[-1500:])
        send("\r")  # dismiss alert
        pump(1)
        send_slash("/cxu-save status")
        check("still off after refusal", wait_for("cxu save: off", 15), plain()[-800:])
    finally:
        try:
            send("\x03")
            pump(1)
            proc.terminate()
        except Exception:
            pass
        shutil.rmtree(home, ignore_errors=True)
        shutil.rmtree(proj, ignore_errors=True)
    print("requests:", [(m, s) for m, s, _ in requests])
    print("cxu-save-check:", "ALL PASS" if not failures else f"{len(failures)} FAILED {failures}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
