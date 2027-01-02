#!/usr/bin/env python3
"""repomap plugin real-flow check (user 2027-01-02).

Isolated HOME + local mock OpenAI-compatible provider, real
TUI in a pty, only the repomap plugin installed, fixture git
repo where core.ml is referenced by three files and leaf.ml
by none:
  status on -> panel ranks core.ml first -> export writes
  .repomap.md (core before leaf, signatures) -> --tokens 100
  rejected with usage -> --stats shows parse then cache hits
  -> model calls the repomap tool and sees core.ml -> off
  refuses panel -> on again -> /icon-mean lists the map icon.
Build main (dune build bin/main.exe) and plugins/repomap
(./build.sh) first.
"""
import fcntl, json, os, pty, re, select, shutil, struct, subprocess
import sys, tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MAIN = os.environ.get("OCOC_MAIN", os.path.join(ROOT, "_build/default/bin/main.exe"))
PLUGIN = os.environ.get("REPOMAP_BUILD", os.path.join(ROOT, "plugins/repomap"))
failures = []
tool_results = []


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
            {"id": "main", "object": "model"}]}).encode()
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
        msgs = req.get("messages", [])
        text = json.dumps(msgs, ensure_ascii=False)
        last_user = ""
        for m in reversed(msgs):
            if m.get("role") == "user":
                c = m.get("content", "")
                last_user = c if isinstance(c, str) else json.dumps(c)
                break
        def chunk(delta, finish=None):
            return ("data: " + json.dumps({
                "id": "chatcmpl-1", "object": "chat.completion.chunk",
                "created": 1, "model": "main",
                "choices": [{"index": 0, "delta": delta,
                             "finish_reason": finish}]}) + "\n\n")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        try:
            if "map please" in last_user and "Repo map" not in text:
                args = json.dumps({"tokens": 1024})
                self.wfile.write(chunk({"role": "assistant", "tool_calls": [
                    {"index": 0, "id": "call_map1", "type": "function",
                     "function": {"name": "repomap", "arguments": ""}}]}).encode())
                self.wfile.write(chunk({"tool_calls": [
                    {"index": 0, "function": {"arguments": args}}]}).encode())
                self.wfile.write(chunk({}, "tool_calls").encode())
            else:
                if "Repo map" in text:
                    tool_results.append(text)
                    reply = "map-seen core=" + ("core.ml" in text and "yes" or "no")
                else:
                    reply = "hello from mock"
                self.wfile.write(chunk(
                    {"role": "assistant", "content": reply}).encode())
                self.wfile.write(chunk({}, "stop").encode())
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass


def main():
    server = ThreadingHTTPServer(("127.0.0.1", 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    home = tempfile.mkdtemp(prefix="repomap-home-")
    proj = tempfile.mkdtemp(prefix="repomap-proj-")
    cfgdir = os.path.join(home, ".config", "opencode")
    plugdir = os.path.join(cfgdir, "plugin", "repomap")
    os.makedirs(plugdir)
    for part in ["server", "tui"]:
        shutil.copy(os.path.join(PLUGIN, part), os.path.join(plugdir, part))
        os.chmod(os.path.join(plugdir, part), 0o755)
    with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
        json.dump({"model": "mock/main",
                   "provider": {"mock": {
                       "npm": "@ai-sdk/openai-compatible", "name": "Mock",
                       "options": {"baseURL": f"http://127.0.0.1:{port}/v1",
                                   "apiKey": "test"},
                       "models": {"main": {
                           "name": "main",
                           "limit": {"context": 200000, "output": 32000},
                           "cost": {"input": 1.0, "output": 2.0}}}}},
                   "permission": {"repomap": "allow"}}, f)
    # fixture: core.ml referenced by a/b/c, leaf.ml by none
    with open(os.path.join(proj, "core.ml"), "w") as f:
        f.write("let build_tool name = name\nlet render_map x = x\n")
    for name in ["a", "b", "c"]:
        with open(os.path.join(proj, name + ".ml"), "w") as f:
            f.write(f"let use_{name} () = build_tool \"{name}\" ^ render_map \"{name}\"\n")
    with open(os.path.join(proj, "leaf.ml"), "w") as f:
        f.write("let lonely_leaf = 42\n")
    subprocess.run(["git", "init", "-q", proj], check=False)
    subprocess.run(["git", "-C", proj, "add", "-A"], check=False)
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

    def wait_for(needle, timeout=25, mark=0):
        end = time.time() + timeout
        while time.time() < end:
            if needle in plain()[mark:]:
                return True
            pump(0.5)
        return needle in plain()[mark:]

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

    try:
        pump(6)
        send("hello\r")
        check("first chat", wait_for("hello from mock", 25), plain()[-600:])
        pump(6)  # lazy plugin load lands

        mark = len(plain())
        send_slash("/repomap status")
        check("status on", wait_for("repomap: on", 20, mark), plain()[-600:])
        send("\x1b")
        pump(1.5)

        mark = len(plain())
        send_slash("/repomap")
        check("panel opens", wait_for("ranked repo map", 20, mark), plain()[-800:])
        check("core.ml ranked in panel",
              wait_for("core.ml", 10, mark), plain()[-800:])
        # rows: 5 files with signatures, then Export
        for _ in range(5):
            send("\x1b[B")
            pump(0.4)
        send("\r")
        pump(2.5)
        exported = os.path.join(proj, ".repomap.md")
        check("export file written", os.path.exists(exported))
        if os.path.exists(exported):
            body = open(exported).read()
            check("export core before leaf",
                  "core.ml" in body and "leaf.ml" in body
                  and body.index("core.ml") < body.index("leaf.ml"), body[:400])
            check("export has signature", "build_tool" in body, body[:400])
        send("\x1b")  # close reopened panel
        pump(1.5)

        mark = len(plain())
        send_slash("/repomap --tokens 100")
        check("bad tokens rejected",
              wait_for("16384", 20, mark), plain()[-600:])
        pump(1.5)

        mark = len(plain())
        send_slash("/repomap --stats")
        check("stats shown", wait_for("cache hits:", 20, mark), plain()[-600:])
        send("\x1b")
        pump(1.5)
        mark = len(plain())
        send_slash("/repomap --stats")
        ok = wait_for("cache hits: 5", 20, mark)
        check("second build all cache hits", ok, plain()[mark:][-600:])
        send("\x1b")
        pump(1.5)

        mark = len(plain())
        send("map please\r")
        check("model tool call sees map",
              wait_for("map-seen core=yes", 30, mark), plain()[-800:])

        mark = len(plain())
        send_slash("/repomap off")
        check("off", wait_for("repomap: off", 20, mark), plain()[-600:])
        pump(1.5)
        mark = len(plain())
        send_slash("/repomap")
        check("panel refuses while off",
              wait_for("repomap is off", 20, mark), plain()[-600:])
        send("\x1b")
        pump(1.5)
        mark = len(plain())
        send_slash("/repomap on")
        check("on again", wait_for("repomap: on", 20, mark), plain()[-600:])
        pump(2)

        mark = len(plain())
        send_slash("/icon-mean")
        check("icon-mean lists repomap",
              wait_for("repomap", 20, mark), plain()[-800:])
        send("\x1b")
        pump(1)
    finally:
        try:
            proc.terminate()
        except Exception:
            pass
        pump(1)
        try:
            proc.kill()
        except Exception:
            pass
    print("FAILURES:", failures if failures else "none")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
