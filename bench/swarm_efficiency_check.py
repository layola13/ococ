# Swarm efficiency check (2027-01-01 feedback):
# fixed 3 workers reused by module over 2 rounds, scoped
# files + report, ledger transcribed!=verified, interface
# conflict, audit out-of-scope block + pass, land gate,
# efficiency metrics, empty delivery auto-retry/not counted,
# 0-active preview/sidebar auto-hide (tui slot via state).
# Build plugins/swarm first. Mock host, local only.
import subprocess, json, os, select, shutil, sys, time, pty

HERE = os.path.dirname(os.path.abspath(__file__))
SERVER = os.environ.get("SWARM_SERVER", os.path.join(HERE, "..", "plugins", "swarm", "server"))
TUI = os.environ.get("SWARM_TUI", os.path.join(HERE, "..", "plugins", "swarm", "tui"))
ROOT = "/tmp/swarm-efficiency-check"
failures = []

def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label + ((" :: " + str(detail)[:500]) if detail and not cond else ""))
    if not cond:
        failures.append(label)

def git(cwd, *args):
    return subprocess.run(["git", "-C", cwd] + list(args), capture_output=True, text=True)

shutil.rmtree(ROOT, ignore_errors=True)
os.makedirs(ROOT + "/home")
repo = ROOT + "/repo"; os.makedirs(repo)
git(repo, "init", "-b", "main")
for name in ["host.txt", "shader.txt", "runtime.txt", "base.txt"]:
    open(os.path.join(repo, name), "w").write("base\n")
git(repo, "add", "-A")
git(repo, "-c", "user.name=t", "-c", "user.email=t@localhost", "commit", "-m", "base")

class Server:
    def __init__(self):
        self.state = ROOT + "/swarm.json"
        env = dict(os.environ, OPENCODE_SWARM_STATE=self.state,
                   HOME=ROOT + "/home", OPENCODE_SWARM_QUOTA_HOST="0")
        self.p = subprocess.Popen([SERVER], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, env=env)
        self.buf = b""; self.spawns = []; self.status = {}
        self.outputs = {}; self.seq = 0; self._id = 0
        self.call("describe", {}); self.call("load", {})
    def readline(self):
        while b"\n" not in self.buf:
            r, _, _ = select.select([self.p.stdout], [], [], 20)
            if not r: raise TimeoutError(self.buf)
            c = os.read(self.p.stdout.fileno(), 65536)
            if not c: raise EOFError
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
                    # resume reuses the same session id
                    sid = par.get("resumeSessionID")
                    if not sid:
                        self.seq += 1; sid = f"ses_{self.seq}"
                    self.spawns.append((sid, par))
                    self.status[sid] = "running"
                    res = {"sessionID": sid, "state": "running"}
                elif meth == "session.status":
                    sid = par.get("sessionID")
                    res = {"sessionID": sid, "state": self.status.get(sid, "idle"),
                           "output": self.outputs.get(sid, "final report text")}
                else:
                    res = {"ok": True}
                self.send({"reverse_id": msg.get("reverse_id"), "result": res})
                continue
            if msg.get("id") == i:
                return msg
    def tool(self, inp):
        r = self.call("tool", {"name": "swarm", "input": inp,
                               "context": {"directory": repo, "sessionID": "ses_coord"}})
        return r.get("result", r)
    def workers(self):
        return {w["name"]: w for w in self.tool({"action": "pool.list", "scope": "all"})["workers"]}
    def settle(self, sid, output="final report text"):
        self.status[sid] = "done"; self.outputs[sid] = output
        # pool.list refresh settles host workers
        self.tool({"action": "pool.list", "scope": "all"})

srv = Server()
# fixed pool prewarm 3, reuse on second call
r = srv.tool({"action": "pool.fixed", "modules": ["host", "shader", "runtime"], "repo": repo})
check("fixed pool created 3", r.get("created") == 3 and r.get("reused") == 0, r)
r = srv.tool({"action": "pool.fixed", "modules": ["host", "shader", "runtime"], "repo": repo})
check("fixed pool reused 3, no new handoff", r.get("created") == 0 and r.get("reused") == 3, r)
ws = srv.workers()
check("fixed slots/modules recorded",
      ws["host"]["fixedSlot"] == 1 and ws["shader"]["module"] == "shader", ws)

# interface register + conflict
r = srv.tool({"action": "interface.register", "name": "GpuBuffer", "definition": "handle:u64", "owner": "host"})
check("interface registered", r.get("ok") is True, r)
r = srv.tool({"action": "interface.register", "name": "GpuBuffer", "definition": "ptr:void"})
check("interface conflict refused", "error" in r and "already registered" in str(r), r)

# scope limit + dispatch by module affinity (round 1)
r = srv.tool({"action": "task.scope", "name": "host",
              "files": [f"f{i}.txt" for i in range(9)]})
check("scope over taskFileLimit refused", "error" in r and "limit" in str(r), r)
r = srv.tool({"action": "workflow.agent", "module": "host",
              "prompt": "transcribe host", "kind": "transcribe",
              "files": ["host.txt"]})
check("dispatch by module reuses host worker",
      r["worker"]["name"] == "host" and r["worker"]["round"] == 1, r)
check("transcribe variant floor medium", r["worker"]["variant"] == "medium", r)
sid1 = srv.spawns[-1][0]
# worker edits scoped file + out-of-scope file
wt = srv.workers()["host"]["worktree"]
open(wt + "/host.txt", "a").write("round1\n")
open(wt + "/evil.txt", "w").write("out of scope\n")
srv.settle(sid1)
w = srv.workers()["host"]
check("round1 done delivered", w["state"] == "done" and w["deliveryStatus"] == "delivered", (w["state"], w.get("deliveryStatus")))
# report must cover scope; out-of-scope report refused
r = srv.tool({"action": "task.report", "name": "host",
              "items": [{"file": "evil.txt", "status": "done"}]})
check("out-of-scope report refused", "error" in r and "outside" in str(r), r)
r = srv.tool({"action": "task.report", "name": "host",
              "items": [{"file": "host.txt", "status": "done"}]})
check("report ok files 1/1", r.get("filesDone") == 1 and r.get("filesTotal") == 1, r)
# ledger transcribed, verified blocked before audit
r = srv.tool({"action": "ledger", "entries": [
    {"upstream": "host.cpp", "upstreamFunction": "init", "target": "host.txt",
     "status": "transcribed", "worker": "host"}]})
check("ledger transcribed counted separately",
      r["stats"]["transcribed"] == 1 and r["stats"]["verified"] == 0, r)
r = srv.tool({"action": "ledger", "entries": [
    {"upstream": "host.cpp", "target": "host.txt", "status": "verified", "worker": "host"}]})
check("verified before audit refused", "error" in r and "audit" in str(r), r)
# audit catches out-of-scope, land blocked
r = srv.tool({"action": "audit.run", "name": "host"})
check("audit fails on out-of-scope",
      r.get("auditPassed") is False and "evil.txt" in str(r.get("outOfScope")), r)
r = srv.tool({"action": "pool.land", "name": "host"})
check("land blocked until audit passes", "audit" in str(r), r)
os.remove(wt + "/evil.txt")
git(wt, "add", "-A")
git(wt, "-c", "user.name=t", "-c", "user.email=t@localhost", "commit", "-m", "drop evil")
r = srv.tool({"action": "audit.run", "name": "host"})
check("audit passes after cleanup", r.get("auditPassed") is True, r)
r = srv.tool({"action": "ledger", "entries": [
    {"upstream": "host.cpp", "target": "host.txt", "status": "verified", "worker": "host"}]})
check("verified after audit ok", r["stats"]["verified"] == 1, r)

# round 2: same worker, resume session, delta brief
r = srv.tool({"action": "workflow.agent", "module": "host",
              "prompt": "round2 delta", "kind": "transcribe", "files": ["host.txt"]})
check("round2 same worker round=2", r["worker"]["name"] == "host" and r["worker"]["round"] == 2, r)
sid2, par2 = srv.spawns[-1]
check("resume passes previous sessionID", par2.get("resumeSessionID") == sid1 and sid2 == sid1, par2)
check("delta brief only (no full worker brief)",
      "swarm delta round 2" in par2.get("prompt", "") and "sa_vm_run" not in par2.get("prompt", ""), par2)
srv.settle(sid2)
srv.tool({"action": "task.report", "name": "host",
          "items": [{"file": "host.txt", "status": "done"}], "commit": True})
r = srv.tool({"action": "efficiency"})
eff = r["efficiency"]
check("efficiency rounds/files/reuse visible",
      eff["rounds"] >= 1 and eff["filesDone"] >= 1 and "suggestions" in eff, eff)

# empty delivery: shader dispatch settles with no final text
r = srv.tool({"action": "workflow.agent", "module": "shader",
              "prompt": "transcribe shader", "kind": "transcribe", "files": ["shader.txt"]})
sid3 = srv.spawns[-1][0]
srv.settle(sid3, output="")
# tick at next tool head auto-retries (spawn again with retry ask)
srv.tool({"action": "pool.list", "scope": "all"})
time.sleep(0.3)
srv.tool({"action": "pool.list", "scope": "all"})
w = srv.workers()["shader"]
retry_prompts = [p.get("prompt", "") for _, p in srv.spawns if "empty-delivery retry" in p.get("prompt", "")]
check("empty delivery auto-retry asked final text", len(retry_prompts) >= 1, srv.spawns)
check("empty delivery not counted done",
      w["state"] != "done" or w["deliveryStatus"] in ("empty", "retrying"), w)
r = srv.tool({"action": "efficiency"})
check("efficiency lists empty/suggestions field", "emptyDeliveries" in r["efficiency"], r)

# name generation reuse
srv.tool({"action": "pool.retire", "name": "runtime"})
r = srv.tool({"action": "pool.add", "name": "runtime", "repo": repo, "spawn": False})
w = srv.workers().get("runtime", {})
check("retired name reused same name generation 2",
      w.get("generation") == 2, (r, w))

srv.p.kill()

# 0-active preview/sidebar auto-hide via tui slot protocol:
# state with only done worker for coordinator session
state = json.load(open(srv.state))
for w in state["workers"]:
    w["state"] = "done"; w["coordinatorSessionID"] = "ses_coord"
    w["finishedAt"] = int(time.time() * 1000)
json.dump(state, open(srv.state, "w"))
env = dict(os.environ, OPENCODE_SWARM_STATE=srv.state, HOME=ROOT + "/home")
master, slave = pty.openpty()
p = subprocess.Popen([TUI], stdin=slave, stdout=slave, env=env, cwd=repo, close_fds=True)
os.close(slave)
time.sleep(1.0)
# ask slots via stdin protocol on the pty
os.write(master, (json.dumps({"id": 1, "method": "describe", "params": {}}) + "\n").encode())
time.sleep(0.5)
os.write(master, (json.dumps({"id": 2, "method": "slot_render", "params": {"sessionID": "ses_coord"}}) + "\n").encode())
time.sleep(1.0)
data = b""
while True:
    r, _, _ = select.select([master], [], [], 0.5)
    if not r: break
    try:
        chunk = os.read(master, 65536)
    except OSError:
        break
    if not chunk: break
    data += chunk
p.kill()
text = data.decode(errors="replace")
check("0 active: no Swarm preview/sidebar text", "0 active" not in text and "Swarm ·" not in text, text[:400])

print("FAILURES:", failures if failures else "none")
sys.exit(1 if failures else 0)
