# Swarm per-worker token usage check (2027-01-01):
# worker rows In/Out/Reason/Cache/rate/Cost/Steps from host
# session.usage, wave totals sum available workers only,
# cost per verified item amortised, unavailable = nulls
# (em dash in panel), never fabricated zeroes.
# Build plugins/swarm first. Mock host, local only.
import subprocess, json, os, select, shutil, sys

HERE = os.path.dirname(os.path.abspath(__file__))
SERVER = os.environ.get("SWARM_SERVER", os.path.join(HERE, "..", "plugins", "swarm", "server"))
ROOT = "/tmp/swarm-worker-tokens-check"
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
open(repo + "/base.txt", "w").write("base\n")
git(repo, "add", "-A")
git(repo, "-c", "user.name=t", "-c", "user.email=t@localhost", "commit", "-m", "base")

USAGE = {
    # ses_1: cache rate 9000/(1000+9000+0)=90%
    "ses_1": {"available": True, "steps": 2, "input": 1000, "output": 500,
              "reasoning": 100, "cacheRead": 9000, "cacheWrite": 0,
              "costs": [{"currency": "USD", "amount": 1.50}]},
    # ses_2: cache rate 1000/(3000+1000+1000)=20%, CNY stays separate
    "ses_2": {"available": True, "steps": 1, "input": 3000, "output": 700,
              "reasoning": 0, "cacheRead": 1000, "cacheWrite": 1000,
              "costs": [{"currency": "USD", "amount": 0.50},
                        {"currency": "CNY", "amount": 7.0}]},
}

class Server:
    def __init__(self):
        self.state = ROOT + "/swarm.json"
        env = dict(os.environ, OPENCODE_SWARM_STATE=self.state,
                   HOME=ROOT + "/home", OPENCODE_SWARM_QUOTA_HOST="0")
        self.p = subprocess.Popen([SERVER], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, env=env)
        self.buf = b""; self.seq = 0; self._id = 0; self.status = {}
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
                    sid = par.get("resumeSessionID")
                    if not sid:
                        self.seq += 1; sid = f"ses_{self.seq}"
                    self.status[sid] = "running"
                    res = {"sessionID": sid, "state": "running"}
                elif meth == "session.status":
                    sid = par.get("sessionID")
                    res = {"sessionID": sid, "state": self.status.get(sid, "idle"),
                           "output": "final report text"}
                elif meth == "session.usage":
                    sid = par.get("sessionID")
                    res = dict(USAGE.get(sid, {"available": False}), sessionID=sid)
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

srv = Server()
srv.tool({"action": "pool.fixed", "modules": ["host", "shader", "runtime"], "repo": repo})
srv.tool({"action": "workflow.agent", "module": "host", "prompt": "host work", "files": ["base.txt"]})
srv.tool({"action": "workflow.agent", "module": "shader", "prompt": "shader work", "files": ["base.txt"]})

r = srv.tool({"action": "usage"})
check("usage action ok", r.get("ok") is True, r)
u = r["usage"]
rows = {row["worker"]: row for row in u["workers"]}
check("host row fields", rows["host"]["available"] is True
      and rows["host"]["input"] == 1000 and rows["host"]["output"] == 500
      and rows["host"]["reasoning"] == 100 and rows["host"]["steps"] == 2, rows.get("host"))
check("host cache rate 90", abs(rows["host"]["cacheRate"] - 90.0) < 0.01, rows.get("host"))
check("shader cache rate 20", abs(rows["shader"]["cacheRate"] - 20.0) < 0.01, rows.get("shader"))
check("runtime unavailable nulls, no fabricated zeroes",
      rows["runtime"]["available"] is False and rows["runtime"]["input"] is None
      and rows["runtime"]["cacheRate"] is None and rows["runtime"]["costs"] == [],
      rows.get("runtime"))
wave = u["wave"]
check("wave sums available only",
      wave["availableWorkers"] == 2 and wave["totalWorkers"] == 3
      and wave["input"] == 4000 and wave["output"] == 1200
      and wave["cacheRead"] == 10000 and wave["cacheWrite"] == 1000
      and wave["steps"] == 3, wave)
check("wave cache rate 10000/15000",
      abs(wave["cacheRate"] - 10000 * 100 / 15000) < 0.01, wave)
costs = {c["currency"]: c["amount"] for c in wave["costs"]}
check("wave costs by currency, never mixed",
      costs == {"USD": 2.0, "CNY": 7.0}, costs)
check("cost per verified null before any verified",
      u["verifiedItems"] == 0 and u["costPerVerified"] is None, u)

# seed 4 verified ledger items in state, re-read
state = json.load(open(srv.state))
state["ledger"] = [{"upstream": f"f{i}.cpp", "target": "base.txt",
                    "status": "verified", "worker": "host"} for i in range(4)]
json.dump(state, open(srv.state, "w"))
r = srv.tool({"action": "usage"})
u = r["usage"]
unit = {c["currency"]: c["amount"] for c in u["costPerVerified"]}
check("cost per verified amortised over 4",
      u["verifiedItems"] == 4 and unit == {"USD": 0.5, "CNY": 1.75}, u)

# pool.list carries usage aggregate + persisted worker usage
r = srv.tool({"action": "pool.list", "scope": "all"})
check("pool.list usage aggregate", r["usage"]["wave"]["input"] == 4000, r.get("usage"))
ws = {w["name"]: w for w in r["workers"]}
check("worker usage persisted in state row",
      ws["host"]["usage"]["available"] is True and ws["host"]["usage"]["input"] == 1000,
      ws["host"].get("usage"))

print("FAILURES", failures)
sys.exit(1 if failures else 0)
