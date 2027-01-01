#!/usr/bin/env python3
"""2.7 cherry-pick #1 live check (subagent_join graduated, #75744).

A. Child starts a non-persistent background shell (sleep 3), then
   writes an early final. The parent must NOT receive the subagent
   report until the background job finishes and the child resumes
   with its result; the report body carries the post-background
   final.
B. Child starts a persistent:true shell (sleep 20) and finishes.
   The report must arrive promptly (persistent never blocks) and
   the process stays alive afterwards.

Usage: cherry27_join_check.py <occ-binary>
"""
import fcntl, json, os, pty, re, select, signal, struct, subprocess, sys
import tempfile, termios, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

REQS = []
LOCK = threading.Lock()
MODE = {"kind": "join"}
PERSIST_PID_FILE = {"path": ""}


class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        body = b'{"object":"list","data":[{"id":"mock-1","object":"model"}]}'
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        text = raw.decode("utf-8", "replace")
        is_title = "Reply with only the title" in text
        with LOCK:
            if not is_title:
                REQS.append((time.time(), text))
        def chunk(delta, finish=None):
            return ("data: " + json.dumps({
                "id": "c1", "object": "chat.completion.chunk", "created": 1,
                "model": "mock-1", "choices": [{"index": 0, "delta": delta,
                "finish_reason": finish}]}) + "\n\n").encode()
        def tool(name, args):
            self.wfile.write(chunk({"role": "assistant", "tool_calls": [
                {"index": 0, "id": "call_1", "type": "function",
                 "function": {"name": name, "arguments": ""}}]}))
            self.wfile.write(chunk({"tool_calls": [
                {"index": 0, "function": {"arguments": json.dumps(args)}}]}))
            self.wfile.write(chunk({}, "tool_calls"))
        def say(content):
            self.wfile.write(chunk({"role": "assistant", "content": content}))
            self.wfile.write(chunk({}, "stop"))
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        try:
            if is_title or "summarize the conversation" in text.lower():
                say("summary")
            elif "CHILD_TASK_XYZ" in text and "PARENT_TASK_XYZ" not in text:
                if "CHILD_BG_RESULT" in text and "background-result" in text:
                    say("CHILD_FINAL_WITH_BG")
                elif "moved to the background" in text:
                    say("CHILD_EARLY_FINAL")
                elif MODE["kind"] == "join":
                    tool("shell", {"command": "sleep 3; echo CHILD_BG_RESULT",
                                   "background": True})
                else:
                    tool("shell", {
                        "command": "echo $$ > %s; sleep 20"
                                   % PERSIST_PID_FILE["path"],
                        "persistent": True, "timeout": 1})
            elif "PARENT_TASK_XYZ" in text:
                if 'state=\\"completed\\"' in text:
                    marker = "REPORT_WITH_BG" if "CHILD_FINAL_WITH_BG" in text \
                        else "REPORT_PERSIST" if "CHILD_EARLY_FINAL" in text \
                        else "REPORT_OTHER"
                    say("PARENT_GOT_REPORT " + marker)
                elif "subagent is working" in text:
                    say("PARENT_WAITING")
                else:
                    tool("subagent", {
                        "agent": "general", "description": "child bg",
                        "model": "mock/mock-1",
                        "prompt": "CHILD_TASK_XYZ run the background thing"})
            else:
                say("OTHER")
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass


ANSI = re.compile(rb"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07|\x1b[()][0-9A-B]")


def clean(buf):
    return ANSI.sub(b" ", buf).decode("utf-8", "replace")


class Term:
    def __init__(self, occ, proj, env):
        self.master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 45, 160, 0, 0))
        self.proc = subprocess.Popen([occ], cwd=proj, env=env, stdin=slave,
                                     stdout=slave, stderr=slave, close_fds=True)
        os.close(slave)
        self.buf = b""

    def drain(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            r, _, _ = select.select([self.master], [], [], 0.02)
            if r:
                try:
                    data = os.read(self.master, 65536)
                except OSError:
                    break
                if not data:
                    break
                self.buf += data

    def wait_for(self, marker, seconds=40):
        end = time.time() + seconds
        while time.time() < end:
            if marker in clean(self.buf):
                return True
            self.drain(0.2)
        return marker in clean(self.buf)

    def send(self, text):
        os.write(self.master, text.encode())
        self.drain(0.6)
        os.write(self.master, b"\r")
        self.drain(0.4)

    def kill(self):
        try:
            self.proc.kill()
        except Exception:
            pass


def run_scenario(occ, kind):
    global REQS
    with LOCK:
        REQS = []
    MODE["kind"] = kind
    server = ThreadingHTTPServer(("127.0.0.1", 0), Mock)
    port = server.server_address[1]
    threading.Thread(target=server.serve_forever, daemon=True).start()
    scratch = tempfile.mkdtemp(prefix="cherry27-")
    home = os.path.join(scratch, "home")
    proj = os.path.join(scratch, "proj")
    cfgdir = os.path.join(home, ".config", "opencode")
    os.makedirs(cfgdir)
    os.makedirs(proj)
    PERSIST_PID_FILE["path"] = os.path.join(proj, "persist.pid")
    with open(os.path.join(cfgdir, "opencode.json"), "w") as f:
        json.dump({"model": "mock/mock-1",
                   "provider": {"mock": {"npm": "@ai-sdk/openai-compatible",
                       "name": "Mock",
                       "options": {"baseURL": f"http://127.0.0.1:{port}/v1",
                                   "apiKey": "test"},
                       "models": {"mock-1": {"name": "Mock 1", "limit":
                                   {"context": 200000, "output": 32000}}}}},
                   "permission": {"shell": "allow", "bash": "allow",
                                  "subagent": "allow"}}, f)
    env = dict(os.environ, HOME=home, TERM="xterm-256color")
    env.pop("OPENCODE_FLAGS", None)
    term = Term(occ, proj, env)
    try:
        term.drain(3)
        t0 = time.time()
        term.send("PARENT_TASK_XYZ delegate please")
        ok = term.wait_for("PARENT_GOT_REPORT", 45)
        elapsed = time.time() - t0
        term.drain(1)
        with LOCK:
            reqs = list(REQS)
        print(f"[{kind}] report_shown={ok} elapsed={elapsed:.1f}s "
              f"requests={len(reqs)}")
        for i, (t, body) in enumerate(reqs):
            tags = [m for m in ("CHILD_TASK_XYZ", "CHILD_EARLY_FINAL",
                                "CHILD_FINAL_WITH_BG", "background-result")
                    if m in body]
            print(f"  req{i+1} t+{t-t0:.1f}s {tags}")
        return ok, elapsed, reqs, clean(term.buf), proj
    finally:
        term.kill()
        server.shutdown()


def main():
    occ = os.path.abspath(sys.argv[1])
    failures = []
    ok, elapsed, reqs, screen, _ = run_scenario(occ, "join")
    if not ok or "REPORT_WITH_BG" not in screen:
        failures.append("join: parent report missing post-background final")
    if elapsed < 3.0:
        failures.append(f"join: report arrived before bg finished ({elapsed:.1f}s)")
    early = [b for _, b in reqs
             if "background-result" in b and "CHILD_EARLY_FINAL" in b
             and "CHILD_FINAL_WITH_BG" not in b]
    if early:
        failures.append("join: early final reported to parent")
    ok, elapsed, reqs, screen, proj = run_scenario(occ, "persist")
    if not ok or "REPORT_PERSIST" not in screen:
        failures.append("persist: report missing")
    child_reqs = [t for t, b in reqs if "CHILD_TASK_XYZ" in b]
    if child_reqs and reqs[-1][0] - child_reqs[0] > 10:
        failures.append("persist: report blocked by persistent shell")
    pid = None
    try:
        with open(os.path.join(proj, "persist.pid")) as f:
            pid = int(f.read().strip())
        os.kill(pid, 0)
        print(f"[persist] process {pid} alive after report")
    except Exception as e:
        failures.append(f"persist: process not alive after report ({e})")
    if pid:
        try:
            os.killpg(pid, signal.SIGKILL)
        except Exception:
            pass
    if failures:
        print("CHERRY27 JOIN CHECK FAIL:", "; ".join(failures))
        sys.exit(1)
    print("CHERRY27 JOIN CHECK OK")


if __name__ == "__main__":
    main()
