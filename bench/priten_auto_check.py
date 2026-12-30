#!/usr/bin/env python3
"""priten auto-follow-up （自动追问） real-flow check (user
2026-12-29, after 0.1.214).

Isolated HOME + local mock OpenAI-compatible provider: chat
model mock/main, generation model hand-typed mock/custom-cheap
(not in config models, probe-gated like /cxu-save). Drives the
real TUI in a pty with only the priten-rule plugin installed:
  status off -> panel custom model -> Test only -> Test &
  enable -> blue P count/interval -> 4 rounds no trigger ->
  5th round generation on custom-cheap, labelled auto question
  sent, main model answers -> duplicate question not sent ->
  generation failure not sent -> manual steer during
  generation pauses -> Esc interrupt during generation pauses
  -> consecutive cap stops interval-1 loop -> off -> wrong
  model probe refused verbatim -> new session defaults off ->
  /priten-auto panel shows cost split.
Build main (dune build bin/main.exe) and the priten plugin
first; PRITEN_BUILD points at the plugin build dir.
"""
import fcntl, json, os, pty, re, select, shutil, struct, subprocess
import sys, tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
PRITEN_BUILD = os.environ.get("PRITEN_BUILD", os.path.join(ROOT, "plugins/priten-rule"))
KNOWN = {"main", "cheap", "custom-cheap"}
requests = []  # (model, kind, last_user) kind: probe|gen|chat
failures = []
gen_mode = {"mode": "ok", "delay": 0.0, "question": "What about edge cases?"}
chat_seq = {"n": 0}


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
        text = json.dumps(msgs, ensure_ascii=False)
        last_user = ""
        for m in reversed(msgs):
            if m.get("role") == "user":
                c = m.get("content", "")
                last_user = c if isinstance(c, str) else json.dumps(c, ensure_ascii=False)
                break
        if "priten auto-follow-up" in text:
            kind = "gen"
        elif model != "main" and last_user.strip() == "hi":
            kind = "probe"
        else:
            kind = "chat"
        requests.append((model, kind, last_user))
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
        if kind == "gen" and gen_mode["mode"] == "fail":
            body = json.dumps({"error": {
                "message": "generation exploded upstream-err-99",
                "type": "server_error"}}).encode()
            self.send_response(500)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if kind == "gen" and gen_mode["delay"]:
            time.sleep(gen_mode["delay"])
        if kind == "gen":
            reply = gen_mode["question"]
        elif kind == "probe":
            reply = "hi"
        else:
            chat_seq["n"] += 1
            reply = f"answer-{chat_seq['n']} to {last_user[:60]}"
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
    home = tempfile.mkdtemp(prefix="priten-auto-home-")
    proj = tempfile.mkdtemp(prefix="priten-auto-proj-")
    cfgdir = os.path.join(home, ".config", "opencode")
    plugdir = os.path.join(cfgdir, "plugin", "priten-rule")
    os.makedirs(plugdir)
    for part in ["server", "tui"]:
        shutil.copy(os.path.join(PRITEN_BUILD, part), os.path.join(plugdir, part))
        os.chmod(os.path.join(plugdir, part), 0o755)
    models = {name: {"name": name, "limit": {"context": 200000, "output": 32000},
                     "cost": {"input": 1.0, "output": 2.0}}
              for name in ["main", "cheap"]}
    with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
        json.dump({"model": "mock/main",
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

    def wait_for(needle, timeout=25):
        end = time.time() + timeout
        while time.time() < end:
            if needle in plain():
                return True
            pump(0.5)
        return needle in plain()

    def wait_count(kind, n, timeout=25):
        end = time.time() + timeout
        while time.time() < end:
            if sum(1 for _, k, _ in requests if k == kind) >= n:
                return True
            pump(0.5)
        return sum(1 for _, k, _ in requests if k == kind) >= n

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

    def chat(text, timeout=25):
        before = chat_seq["n"]
        send(text + "\r")
        ok = wait_count("chat", before + 1, timeout)
        pump(2.5)
        return ok

    def kind_count(kind):
        return sum(1 for _, k, _ in requests if k == kind)

    def auto_chats():
        return [u for _, k, u in requests
                if k == "chat" and "priten" in u and "自动追问" in u]

    try:
        pump(6)
        check("first chat", chat("hello zero"))
        pump(8)  # lazy plugin load lands
        send_slash("/priten-rule status")
        check("status off default", wait_for("priten auto: off", 20), plain()[-800:])

        # panel number prompts start empty: typing 3 over the
        # current 5 must set interval 3, not append to 53 (the
        # 2026-12-30 "interval 3/5 both invalid" bug: 3->53,
        # 5->55, trigger a full 53 rounds away). Set 3, then
        # back to 5, same for max consecutive 3 (was 33 =
        # invalid), through the real panel rows.
        def panel_number(downs, value, expect):
            # fresh-text waits: plain() is cumulative, so a
            # plain wait_for("Choose model") returns instantly
            # on the second panel open and the keys race the
            # dialog (typed into the composer instead)
            def wait_fresh(mark, needle, timeout=25):
                end = time.time() + timeout
                while time.time() < end:
                    if needle in plain()[mark:]:
                        return True
                    pump(0.4)
                return needle in plain()[mark:]

            mark = len(plain())
            send_slash("/priten-rule")
            wait_fresh(mark, "Choose model", 25)
            pump(1)
            for _ in range(downs):
                send("\x1b[B")
                pump(0.5)
            send("\r")  # number prompt (Choose model is idx1)
            pump(1.5)
            mark = len(plain())
            send(value + "\r")
            ok = wait_fresh(mark, expect, 20)
            pump(3)  # toast settles; reopening instantly races it
            return ok

        check("panel interval 3 not 53",
              panel_number(2, "3", "interval 3 (one"), plain()[-800:])
        check("panel interval back to 5 not 35",
              panel_number(2, "5", "interval 5 (one"), plain()[-800:])
        check("panel max 3 not 33",
              panel_number(3, "3", "max consecutive 3 (auto"),
              plain()[-800:])

        # panel: hand-typed custom model + test button + enable
        # (/priten-rule on with no model goes straight to the
        # model picker since 0.1.222)
        send_slash("/priten-rule on")
        check("picker opens", wait_for("Custom provider/model", 25), plain()[-800:])
        check("panel cost split", "cheap" in plain()[-4000:] or "成本" in plain()[-4000:])
        check("model list", wait_for("Custom provider/model", 15), plain()[-800:])
        send("\r")  # custom entry first row
        pump(1.5)
        send("mock/custom-cheap\r")
        check("test & enable action", wait_for("Test & enable", 15), plain()[-800:])
        send("\x1b[B")  # Test only
        pump(0.8)
        send("\r")
        check("test only passed", wait_for("test passed", 25), plain()[-800:])
        send("\r")  # dismiss alert -> back to actions
        pump(1.5)
        check("back to actions", wait_for("Test & enable", 15))
        send("\r")  # Test & enable (first row)
        check("enable toast", wait_for("on · mock/custom-cheap", 25), plain()[-800:])
        check("probe hit custom-cheap",
              any(m == "custom-cheap" and k == "probe" for m, k, _ in requests),
              requests)
        pump(2)
        check("blue P indicator count", "P 0/5" in plain()[-6000:], plain()[-2000:])

        # default interval 5: four rounds no trigger, fifth fires
        for i in range(1, 5):
            chat(f"round {i}")
        pump(3)
        check("no generation before 5", kind_count("gen") == 0, requests)
        chat("round 5")
        check("generation on 5th", wait_count("gen", 1, 25), requests)
        check("generation model custom-cheap",
              [m for m, k, _ in requests if k == "gen"] == ["custom-cheap"], requests)
        check("auto question sent labelled",
              wait_for("What about edge cases?", 25) and len(auto_chats()) == 1,
              (plain()[-800:], requests))
        pump(3)
        check("main model answers auto",
              [m for m, k, u in requests if k == "chat" and "自动追问" in u] == ["main"],
              requests)

        # duplicate: auto answer counted 1, four manual rounds -> due,
        # same question generated -> not sent
        for i in range(6, 10):
            chat(f"round {i}")
        check("duplicate generation attempted", wait_count("gen", 2, 25), requests)
        pump(4)
        check("duplicate not sent", len(auto_chats()) == 1, requests)
        send_slash("/priten-rule status")
        check("duplicate note in status", wait_for("duplicate", 20), plain()[-800:])

        # generation failure: five manual rounds -> due, 500 -> not sent
        gen_mode["mode"] = "fail"
        for i in range(10, 15):
            chat(f"round {i}")
        check("failure generation attempted", wait_count("gen", 3, 25), requests)
        pump(4)
        check("failure not sent", len(auto_chats()) == 1, requests)
        gen_mode["mode"] = "ok"

        # manual steer during generation pauses this round
        send_slash("/priten-rule interval 1")
        check("interval set", wait_for("interval 1", 20), plain()[-800:])
        gen_mode["question"] = "Steer pause question?"
        gen_mode["delay"] = 6.0
        before_auto = len(auto_chats())
        send("steer round\r")
        wait_for("to steer round", 25)  # answer lands, generation in flight
        send("manual steer text\r")
        pump(12)
        check("manual steer pauses auto", len(auto_chats()) == before_auto, requests)
        check("steer itself answered",
              any("manual steer text" in u for _, k, u in requests if k == "chat"),
              requests)
        gen_mode["delay"] = 0.0
        pump(3)

        # Esc interrupt during generation pauses this round
        # (steer turn completion may itself have triggered; settle first)
        send_slash("/priten-rule interval 5")
        pump(2)
        send_slash("/priten-rule interval 1")
        pump(2)
        gen_mode["question"] = "Interrupt pause question?"
        gen_mode["delay"] = 6.0
        before_auto = len(auto_chats())
        send("interrupt round\r")
        wait_for("to interrupt round", 25)
        send("\x1b")  # double-esc interrupt: first arms, second fires
        pump(0.6)
        send("\x1b")
        pump(12)
        check("interrupt pauses auto", len(auto_chats()) == before_auto, requests)
        gen_mode["delay"] = 0.0

        # consecutive cap: interval 1, max 2 -> exactly two autos
        send_slash("/priten-rule max 2")
        pump(2)
        questions = iter(["Cap question one?", "Cap question two?",
                          "Cap question three?"])
        gen_mode["question"] = next(questions)
        before_auto = len(auto_chats())
        send("cap round\r")
        # swap question as each generation lands
        deadline = time.time() + 40
        seen_gen = kind_count("gen")
        while time.time() < deadline and len(auto_chats()) < before_auto + 2:
            pump(0.5)
            if kind_count("gen") > seen_gen:
                seen_gen = kind_count("gen")
                try:
                    gen_mode["question"] = next(questions)
                except StopIteration:
                    pass
        pump(6)
        check("consecutive cap stops at 2",
              len(auto_chats()) == before_auto + 2, requests)

        # off: no more generation
        send_slash("/priten-rule off")
        check("off toast", wait_for("priten auto: off", 20), plain()[-800:])
        before_gen = kind_count("gen")
        chat("after off")
        pump(3)
        check("no generation after off", kind_count("gen") == before_gen, requests)

        # wrong model: probe refused verbatim, stays off
        send_slash("/priten-rule on mock/nope-42")
        check("wrong model refused", wait_for("not enabled", 25), plain()[-1000:])
        check("upstream error verbatim", "upstream-err-42" in plain(), plain()[-1500:])
        send("\r")
        pump(1)
        send_slash("/priten-rule status")
        check("still off after refusal", wait_for("priten auto: off", 15), plain()[-800:])

        # new session defaults off; /priten-auto panel alias + cost
        send("/new\r")
        pump(3)
        send_slash("/priten-rule status")
        check("new session status off", wait_for("priten auto: off", 15), plain()[-800:])
        send_slash("/priten-auto")
        check("priten-auto panel", wait_for("Choose model", 25), plain()[-800:])
        send("\x1b")
        pump(1)
    finally:
        try:
            send("\x03")
            pump(1)
            proc.terminate()
        except Exception:
            pass
        shutil.rmtree(home, ignore_errors=True)
        shutil.rmtree(proj, ignore_errors=True)
    print("requests:", [(m, k) for m, k, _ in requests])
    print("priten-auto-check:", "ALL PASS" if not failures else f"{len(failures)} FAILED {failures}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
