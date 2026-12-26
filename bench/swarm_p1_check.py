# Regression (swarm P1 audit, 2026-12-26):
#  1. HOME/root auto-git-init guard bypassed by trailing slash,
#     ".", "..", symlink; existing .gitignore that does not
#     ignore secrets let auto initial commit sweep them in.
#  2. State lock file unopenable degraded to unlocked writes.
#  3. Queued (not done) worker could be landed early.
#  4. Reused worker kept landStatus=landed/SHAs, so land
#     all:true skipped its new work; stale callbacks could
#     settle a newer run.
# Build plugins/swarm first, then run; all checks must PASS.
# Mock host only, local dirs only, no network.
import subprocess, json, os, select, shutil, sys

HERE = os.path.dirname(os.path.abspath(__file__))
SERVER = os.environ.get("SWARM_SERVER", os.path.join(HERE, "..", "plugins", "swarm", "server"))
ROOT = os.environ.get("SWARM_P1_ROOT", "/tmp/swarm-p1-check")
failures = []

def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label + ((" :: " + str(detail)[:400]) if detail and not cond else ""))
    if not cond:
        failures.append(label)

def git(cwd, *args):
    return subprocess.run(["git", "-C", cwd] + list(args),
                          capture_output=True, text=True)

def make_repo(path):
    os.makedirs(path)
    git(path, "init", "-b", "main")
    with open(path + "/base.txt", "w") as f:
        f.write("base\n")
    git(path, "add", "-A")
    git(path, "-c", "user.name=t", "-c", "user.email=t@localhost",
        "commit", "-m", "base")

class Server:
    def __init__(self, tag, home):
        self.dir = os.path.join(ROOT, tag)
        os.makedirs(self.dir, exist_ok=True)
        self.state = self.dir + "/swarm.json"
        env = dict(os.environ, OPENCODE_SWARM_STATE=self.state,
                   HOME=home, OPENCODE_SWARM_QUOTA_HOST="0")
        self.p = subprocess.Popen([SERVER], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, env=env)
        self.buf = b""; self.spawns = []; self.status = {}
        self.seq = 0; self._id = 0
        self.call("describe", {}); self.call("load", {})

    def readline(self):
        while b"\n" not in self.buf:
            r, _, _ = select.select([self.p.stdout], [], [], 20)
            if not r:
                raise TimeoutError(self.buf)
            c = os.read(self.p.stdout.fileno(), 65536)
            if not c:
                raise EOFError
            self.buf += c
        line, self.buf = self.buf.split(b"\n", 1)
        return line.decode()

    def send(self, o):
        self.p.stdin.write((json.dumps(o) + "\n").encode()); self.p.stdin.flush()

    def call(self, method, params):
        self._id += 1; i = self._id
        self.send({"id": i, "method": method, "params": params})
        while True:
            msg = json.loads(self.readline())
            if "method" in msg:
                meth, par = msg["method"], msg.get("params") or {}
                if meth == "session.spawn":
                    self.seq += 1; sid = f"ses_{self.seq}"
                    self.spawns.append((sid, par)); self.status.setdefault(sid, "running")
                    res = {"sessionID": sid, "state": "running"}
                elif meth == "session.status":
                    sid = par.get("sessionID")
                    res = {"sessionID": sid, "state": self.status.get(sid, "idle"),
                           "output": "out"}
                else:
                    res = {"ok": True}
                self.send({"reverse_id": msg.get("reverse_id"), "result": res})
                continue
            if msg.get("id") == i:
                return msg

    def tool(self, inp, directory):
        r = self.call("tool", {"name": "swarm", "input": inp,
                               "context": {"directory": directory}})
        return r.get("result", r)

    def workers(self, directory):
        return {w["name"]: w for w in
                self.tool({"action": "pool.list"}, directory)["workers"]}

    def kill(self):
        self.p.kill()

shutil.rmtree(ROOT, ignore_errors=True)
os.makedirs(ROOT)

# ---- 1a: HOME guard, every spelling ----
for tag, spelling in [("slash", "{home}/"), ("dot", "{home}/."),
                      ("dotdot", "{home}/sub/.."), ("link", "{root}/homelink")]:
    home = os.path.join(ROOT, "home-" + tag)
    os.makedirs(home + "/sub")
    with open(home + "/notes.txt", "w") as f:
        f.write("private\n")
    if tag == "link":
        os.symlink(home, ROOT + "/homelink")
    srv = Server("s1" + tag, home)
    target = spelling.format(home=home, root=ROOT)
    r = srv.tool({"action": "pool.add", "name": "h1", "repo": target,
                  "worktree": True, "spawn": False}, target)
    check(f"1a HOME via {tag} refused, no .git created",
          "error" in r and not os.path.exists(home + "/.git"), r)
    srv.kill()

# root spelling: only against a fixed binary (a buggy one
# would git init /), so opt-in via env
if os.environ.get("SWARM_P1_ALLOW_ROOT_TEST") == "1":
  srv = Server("s1root", ROOT + "/home-root")
  os.makedirs(ROOT + "/home-root", exist_ok=True)
  r = srv.tool({"action": "pool.add", "name": "r1", "repo": "/tmp/../",
                "worktree": True, "spawn": False}, "/")
  check("1a root via /tmp/../ refused", "error" in r, r)
  srv.kill()

# ---- 1b: existing .gitignore not ignoring secrets ----
proj = ROOT + "/proj-secrets"
os.makedirs(proj)
with open(proj + "/.gitignore", "w") as f:
    f.write("node_modules/\n")
for name in [".env", "id_rsa", "cert.pem", "credentials.json", "app.txt"]:
    with open(os.path.join(proj, name), "w") as f:
        f.write("x\n")
os.makedirs(proj + "/.ssh")
with open(proj + "/.ssh/config", "w") as f:
    f.write("x\n")
srv = Server("s1secrets", ROOT + "/home-secrets")
os.makedirs(ROOT + "/home-secrets", exist_ok=True)
r = srv.tool({"action": "pool.add", "name": "w1", "repo": proj,
              "worktree": True, "spawn": False}, proj)
tracked = git(proj, "ls-files").stdout.split()
check("1b sensitive files refused/excluded, none tracked",
      not (set(tracked) & {".env", "id_rsa", "cert.pem",
                           "credentials.json", ".ssh/config"})
      and ("error" in r and ".env" in str(r) or "app.txt" in tracked),
      (r, tracked))
srv.kill()

# 1c: fresh dir (no .gitignore): default ignore keeps secrets out,
# auto-init still works for the project files.
proj2 = ROOT + "/proj-fresh"
os.makedirs(proj2)
for name in [".env", "key.pem", "app.txt"]:
    with open(os.path.join(proj2, name), "w") as f:
        f.write("x\n")
srv = Server("s1fresh", ROOT + "/home-fresh")
os.makedirs(ROOT + "/home-fresh", exist_ok=True)
r = srv.tool({"action": "pool.add", "name": "w1", "repo": proj2,
              "worktree": True, "spawn": False}, proj2)
tracked = git(proj2, "ls-files").stdout.split()
check("1c fresh auto-init works, secrets untracked",
      "error" not in r and "app.txt" in tracked
      and ".env" not in tracked and "key.pem" not in tracked,
      (r, tracked))
srv.kill()

# ---- 2: lock file unopenable -> error, no state write ----
srvdir = ROOT + "/s2"
os.makedirs(srvdir + "/swarm.json.lock")  # a directory: openfile fails
home2 = ROOT + "/home2"; os.makedirs(home2)
repo2 = ROOT + "/repo2"; make_repo(repo2)
srv = Server("s2", home2)
r = srv.tool({"action": "config.set", "threads": 2}, repo2)
check("2 lock failure errors and writes no state",
      "error" in r and "lock" in str(r).lower()
      and not os.path.exists(srv.state), r)
srv.kill()

# ---- 3: queued worker cannot land ----
repo3 = ROOT + "/repo3"; make_repo(repo3)
home3 = ROOT + "/home3"; os.makedirs(home3)
srv = Server("s3", home3)
srv.tool({"action": "config.set", "threads": 1}, repo3)
srv.tool({"action": "pool.add", "name": "w1", "repo": repo3,
          "spawn": False}, repo3)
w1 = srv.workers(repo3)["w1"]
with open(w1["worktree"] + "/queued-work.txt", "w") as f:
    f.write("not yet\n")
srv.tool({"action": "workflow.agent", "name": "alpha", "prompt": "A",
          "worktree": False}, repo3)
r = srv.tool({"action": "workflow.agent", "name": "w1", "prompt": "B"}, repo3)
check("3 setup: w1 queued", r["worker"]["state"] == "queued", r)
head_before = git(repo3, "rev-parse", "HEAD").stdout.strip()
r = srv.tool({"action": "pool.land", "name": "w1"}, repo3)
res = (r.get("results") or [{}])[0]
check("3 queued land refused, main untouched",
      res.get("landed") is not True and "queued" in str(r)
      and git(repo3, "rev-parse", "HEAD").stdout.strip() == head_before
      and not os.path.exists(repo3 + "/queued-work.txt"), r)
srv.kill()

# ---- 4: reuse clears land state, run id advances, land all ----
repo4 = ROOT + "/repo4"; make_repo(repo4)
home4 = ROOT + "/home4"; os.makedirs(home4)
srv = Server("s4", home4)
srv.tool({"action": "pool.add", "name": "w1", "repo": repo4,
          "spawn": False}, repo4)
w1 = srv.workers(repo4)["w1"]
r = srv.tool({"action": "workflow.agent", "name": "w1", "prompt": "TASK-1"}, repo4)
sid1 = r["worker"]["sessionID"]; run1 = r["worker"].get("taskRunId")
with open(w1["worktree"] + "/one.txt", "w") as f:
    f.write("one\n")
srv.status[sid1] = "done"
check("4 setup: task1 done", srv.workers(repo4)["w1"]["state"] == "done")
r = srv.tool({"action": "pool.land", "name": "w1"}, repo4)
check("4 setup: task1 landed", (r.get("results") or [{}])[0].get("landed") is True
      and os.path.exists(repo4 + "/one.txt"), r)
w1 = srv.workers(repo4)["w1"]
check("4 setup: landStatus landed + auto-retired", w1["landStatus"] == "landed"
      and w1["state"] == "retired", w1)
r = srv.tool({"action": "workflow.agent", "name": "w1", "prompt": "TASK-2"}, repo4)
w1 = r["worker"]
check("4 re-dispatch increments retired name, fresh land state",
      w1["name"] == "w1-2" and w1.get("requestedName") == "w1"
      and w1["landStatus"] == "" and w1["committedSha"] == ""
      and w1["landedSha"] == "", w1)
sid2 = w1["sessionID"]
# stale worker-done for the previous run must not settle this one
srv.call("emit_event", {"event": {
    "type": "board.message", "kind": "worker-done", "channel": "swarm",
    "text": f"worker {sid1} done (stale)",
    "meta": {"to": "coordinator", "sessionID": sid1, "state": "done",
             "taskRunId": run1}}})
check("4 stale worker-done does not settle new run",
      srv.workers(repo4)["w1-2"]["state"] == "running",
      srv.workers(repo4)["w1-2"])
with open(w1["worktree"] + "/two.txt", "w") as f:
    f.write("two\n")
srv.status[sid2] = "done"
check("4 task2 done", srv.workers(repo4)["w1-2"]["state"] == "done")
r = srv.tool({"action": "pool.land", "all": True}, repo4)
check("4 land all lands reused worker's new work",
      r.get("landed") == 1 and os.path.exists(repo4 + "/two.txt"), r)
srv.kill()


# ---- extra edges ----
# force lands error worker, default refuses idle
repo5 = ROOT + "/repo5"; make_repo(repo5)
home5 = ROOT + "/home5"; os.makedirs(home5)
srv = Server("s5", home5)
srv.tool({"action": "pool.add", "name": "w1", "repo": repo5, "spawn": False}, repo5)
r = srv.tool({"action": "pool.land", "name": "w1"}, repo5)
check("3 idle land refused by default",
      (r.get("results") or [{}])[0].get("landed") is not True, r)
w1 = srv.workers(repo5)["w1"]
with open(w1["worktree"] + "/err-work.txt", "w") as f:
    f.write("partial\n")
r = srv.tool({"action": "workflow.agent", "name": "w1", "prompt": "E"}, repo5)
srv.status[r["worker"]["sessionID"]] = "error"
check("3 setup error state", srv.workers(repo5)["w1"]["state"] == "error")
r = srv.tool({"action": "pool.land", "name": "w1"}, repo5)
check("3 error land refused by default",
      (r.get("results") or [{}])[0].get("landed") is not True
      and not os.path.exists(repo5 + "/err-work.txt"), r)
r = srv.tool({"action": "pool.land", "name": "w1", "force": True}, repo5)
check("3 force:true lands error worker",
      (r.get("results") or [{}])[0].get("landed") is True
      and os.path.exists(repo5 + "/err-work.txt"), r)
# sensitive file in worker worktree: auto-commit/land refuses, named
r = srv.tool({"action": "workflow.agent", "name": "w1", "prompt": "S"}, repo5)
w1 = r["worker"]
with open(w1["worktree"] + "/.env", "w") as f:
    f.write("SECRET=1\n")
with open(w1["worktree"] + "/ok.txt", "w") as f:
    f.write("ok\n")
srv.status[r["worker"]["sessionID"]] = "done"
srv.workers(repo5)
r = srv.tool({"action": "pool.land", "name": w1["name"]}, repo5)
tracked = git(repo5, "ls-files").stdout.split()
check("1 worker .env auto-commit refused and named, not landed",
      ".env" in str(r) and ".env" not in tracked
      and (r.get("results") or [{}])[0].get("landed") is not True, r)
os.remove(w1["worktree"] + "/.env")
r = srv.tool({"action": "pool.land", "name": w1["name"]}, repo5)
check("1 land succeeds after .env removed",
      (r.get("results") or [{}])[0].get("landed") is True
      and os.path.exists(repo5 + "/ok.txt"), r)
srv.kill()

# lock failure with existing state: file byte-identical after
srv = Server("s6", home5)
srv.tool({"action": "config.set", "threads": 3}, repo5)
before = open(srv.state, "rb").read()
srv.kill()
os.remove(srv.state + ".lock")
os.makedirs(srv.state + ".lock")
srv = Server("s6", home5)
r = srv.tool({"action": "config.set", "threads": 4}, repo5)
check("2 lock failure leaves existing state untouched",
      "error" in r and open(srv.state, "rb").read() == before, r)
srv.kill()

# HOME that is already a repo with HEAD: no auto-init needed, allowed
home7 = ROOT + "/home7"; make_repo(home7)
srv = Server("s7", home7)
r = srv.tool({"action": "pool.add", "name": "w1", "repo": home7 + "/",
              "worktree": True, "spawn": False}, home7)
check("1 HOME existing repo with HEAD allowed",
      "error" not in r and r["worker"]["state"] == "idle", r)
srv.kill()
# HOME unborn repo: initial commit refused
home8 = ROOT + "/home8"; os.makedirs(home8)
git(home8, "init", "-b", "main")
with open(home8 + "/notes.txt", "w") as f:
    f.write("private\n")
srv = Server("s8", home8)
r = srv.tool({"action": "pool.add", "name": "w1", "repo": home8 + "/.",
              "worktree": True, "spawn": False}, home8)
check("1 HOME unborn repo initial commit refused",
      "error" in r and git(home8, "ls-files").stdout.strip() == "", r)
srv.kill()

print("FAILURES:", failures if failures else "none")
sys.exit(1 if failures else 0)
