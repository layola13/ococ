#!/usr/bin/env python3
"""cxu save call-limit real-flow check (user 2026-12-29).

Provider cap is per model per session (100 measured; switching
model continues). /cxu-save gains a call-limit option (default
off, default value 80) plus a rotate switch
「到达上限新开 session id」 (default off):

  A rotate OFF: at limit-2 the cheap save model compacts in
    place, same UI session, same upstream session id, count
    resets, chat continues on the expensive model.
  B rotate ON: compaction, then the upstream session id
    rotates internally (headers change), same UI session /
    conversation, count resets.
  C summary failure: visible notice, stays in the session,
    history intact, no rotation, count not reset, chat still
    answers.

Mock records (model, is_summary, x-opencode-session-id).
Build main + cxu plugin first; CXU_BUILD points at the plugin
build dir (server/tui/frontend/cxu).
"""
import fcntl, json, os, pty, re, select, shutil, struct, subprocess
import sys, tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
CXU_BUILD = os.environ.get("CXU_BUILD", "/tmp/cxu-save-build")
KNOWN = {"expensive", "cheap", "flaky"}
requests = []  # (model, is_summary, upstream_session_id)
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
        text = json.dumps(req.get("messages", []))
        is_summary = "MUST summarize" in text or "Update the existing checkpoint" in text
        upstream = self.headers.get("x-opencode-session-id", "")
        requests.append((model, is_summary, upstream))
        if model == "flaky" and is_summary:
            body = json.dumps({"error": {
                "message": "summary boom-7",
                "type": "invalid_request_error"}}).encode()
            self.send_response(400)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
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
        reply = ("## Objective\n- limit check\n\n## Next Move\n1. continue"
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
    home = tempfile.mkdtemp(prefix="cxu-limit-home-")
    proj = tempfile.mkdtemp(prefix="cxu-limit-proj-")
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
              for name in ["expensive", "cheap", "flaky"]}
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
            if needle in plain()[max(0, start - 3000):]:
                return True
            pump(0.5)
        return needle in plain()

    def send(text):
        os.write(master, text.encode())

    def send_slash(text):
        head, _, rest = text.partition(" ")
        send(head)
        pump(1.5)
        if rest:
            send(" " + rest)
            pump(1.0)
            send("\r")
        else:
            send("\r")
            pump(1.0)
            send("\r")

    def chats():
        return [(m, u) for m, s, u in requests if not s]

    def summaries():
        return [(m, u) for m, s, u in requests if s]

    def turn(text):
        before = len(chats())
        send(text + "\r")
        ok = wait_for("hello from mock", 30)
        pump(2)
        return ok and len(chats()) > before

    try:
        pump(6)
        check("turn1 expensive", turn("hello one"))
        check("chat on expensive", chats()[-1][0] == "expensive", requests)
        upstream0 = chats()[-1][1]
        check("upstream id present", upstream0 != "", requests)
        pump(8)  # lazy plugin load

        # panel carries both new options
        send_slash("/cxu-save")
        check("panel call-limit row", wait_for("对话次数上限", 25), plain()[-1000:])
        for _ in range(6):
            send("\x1b[B")
            pump(0.6)
        check("panel rotate row", "到达上限新开 session id" in plain(), plain()[-1000:])
        send("\x1b")
        pump(1.5)

        send_slash("/cxu-save on mock/cheap")
        check("save on", wait_for("cxu save: on", 25), plain()[-800:])
        send_slash("/cxu-save limit on 5")
        check("limit on toast", wait_for("5", 15), plain()[-800:])
        send_slash("/cxu-save status")
        check("status shows count/limit 1/5", wait_for("1/5", 15), plain()[-800:])

        # A: rotate OFF (default). count: t1=1, t2=2, t3=3 -> t4 triggers
        check("turn2", turn("hello two"))
        check("turn3", turn("hello three"))
        check("no summary yet", summaries() == [], requests)
        check("turn4 answers after in-place compaction", turn("hello four"))
        check("summary on cheap", summaries()[-1:] and summaries()[-1][0] == "cheap", requests)
        check("summary same upstream id", summaries()[-1:] and summaries()[-1][1] == upstream0, requests)
        check("chat still expensive", chats()[-1][0] == "expensive", requests)
        check("A upstream id unchanged", chats()[-1][1] == upstream0, requests)
        check("A notice in place", "compacted in place" in plain(), plain()[-1500:])
        send_slash("/cxu-save status")
        check("A count reset 1/5", wait_for("1/5", 15), plain()[-800:])
        check("no HANDOFF.md", not os.path.exists(os.path.join(proj, "HANDOFF.md")))
        check("no AGENTS.md", not os.path.exists(os.path.join(proj, "AGENTS.md")))

        # B: rotate ON. count now 1; t5=2 t6=3 -> t7 triggers + rotates
        send_slash("/cxu-save rotate on")
        pump(2)
        check("turn5", turn("hello five"))
        check("turn6", turn("hello six"))
        n_summaries = len(summaries())
        check("turn7 answers after rotation", turn("hello seven"))
        check("B summary on cheap", summaries()[-1:] and summaries()[-1][0] == "cheap"
              and len(summaries()) == n_summaries + 1, requests)
        check("B summary on old upstream id",
              summaries()[-1:] and summaries()[-1][1] == upstream0, requests)
        upstream1 = chats()[-1][1]
        check("B upstream id rotated", upstream1 != "" and upstream1 != upstream0,
              requests)
        check("B notice rotated", "session id rotated" in plain(), plain()[-1500:])
        send_slash("/cxu-save status")
        check("B count reset 1/5", wait_for("1/5", 15), plain()[-800:])
        # same UI conversation: earlier turns still in transcript
        check("B same conversation", "hello one" in plain())

        # B2: rotate OFF clears the upstream override through
        # the SDK hook: next chat carries the real session id.
        # count 1 -> this turn 2.
        send_slash("/cxu-save rotate off")
        pump(2)
        check("turn after rotate off", turn("hello again"))
        check("B2 upstream id cleared to real",
              chats()[-1][1] == upstream0, requests)
        send_slash("/cxu-save rotate on")
        pump(2)

        # C: summary failure stays, no rotation, count not reset.
        # count 2; t8=3 -> t9 triggers, summary fails (flaky)
        send_slash("/cxu-save on mock/flaky")
        check("flaky save on (probe ok)", wait_for("cxu save: on", 25), plain()[-800:])
        check("turn8", turn("hello eight"))
        check("turn9 still answers", turn("hello nine"))
        check("C failure notice", "compaction failed" in plain(), plain()[-2000:])
        check("C upstream error verbatim", "summary boom-7" in plain(), plain()[-2000:])
        check("C upstream id unchanged", chats()[-1][1] == upstream0, requests)
        send_slash("/cxu-save status")
        check("C count not reset 4/5", wait_for("4/5", 15), plain()[-800:])
        check("no HANDOFF.md after C",
              not os.path.exists(os.path.join(proj, "HANDOFF.md")))
        check("no AGENTS.md after C",
              not os.path.exists(os.path.join(proj, "AGENTS.md")))
    finally:
        try:
            send("\x03")
            pump(1)
            proc.terminate()
        except Exception:
            pass
        shutil.rmtree(home, ignore_errors=True)
        shutil.rmtree(proj, ignore_errors=True)
    print("requests:", requests)
    print("cxu-save-limit-check:",
          "ALL PASS" if not failures else f"{len(failures)} FAILED {failures}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
