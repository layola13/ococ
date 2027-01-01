# Regression (audit R3/R4/R5, 2026-12-26): swarm queue semantics.
#  R3 same-name dispatch over a queued task silently overwrote it.
#  R4 queued dispatch lost its model/agent/parent session on promotion.
#  R5 completed workers still showed "running" (refresh dirty dropped
#     in promote/start, host status "idle" never settled, worker-done
#     board evidence ignored on redelivery / spawn-record race,
#     zombie pid read as alive, panel snapshot never refreshed).
# Build plugins/swarm first (server+tui), then run this; all checks
# must print PASS. Mock host only (reverse RPC over stdio), no network.
import subprocess, json, os, select, shutil, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
SERVER = os.environ.get("SWARM_SERVER", os.path.join(HERE, "..", "plugins", "swarm", "server"))
ROOT = os.environ.get("SWARM_QUEUE_ROOT", "/tmp/swarm-queue-check")
shutil.rmtree(ROOT, ignore_errors=True)
os.makedirs(ROOT + "/repo")
env = dict(os.environ, OPENCODE_SWARM_STATE=ROOT + "/swarm.json",
           HOME=ROOT + "/home", OPENCODE_SWARM_QUOTA_HOST="0")
p = subprocess.Popen([SERVER], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)
buf = b""; spawns = []; status = {}; seq = [0]; _id = [0]; failures = []

def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label + ((" :: " + str(detail)) if detail and not cond else ""))
    if not cond: failures.append(label)

def readline():
    global buf
    while b"\n" not in buf:
        r, _, _ = select.select([p.stdout], [], [], 15)
        if not r: raise TimeoutError(buf)
        c = os.read(p.stdout.fileno(), 65536)
        if not c: raise EOFError
        buf += c
    line, buf = buf.split(b"\n", 1); return line.decode()

def send(o): p.stdin.write((json.dumps(o) + "\n").encode()); p.stdin.flush()

def call(method, params):
    _id[0] += 1; i = _id[0]; send({"id": i, "method": method, "params": params})
    while True:
        msg = json.loads(readline())
        if "method" in msg:
            meth, par = msg["method"], msg.get("params") or {}
            if meth == "session.spawn":
                seq[0] += 1; sid = f"ses_{seq[0]}"
                spawns.append((sid, par)); status.setdefault(sid, "running")
                res = {"sessionID": sid, "state": "running"}
            elif meth == "session.status":
                sid = par.get("sessionID")
                res = {"sessionID": sid, "state": status.get(sid, "idle"), "output": "out"}
            else:
                res = {"ok": True}
            send({"reverse_id": msg.get("reverse_id"), "result": res}); continue
        if msg.get("id") == i: return msg

def tool(inp, ctx=None):
    r = call("tool", {"name": "swarm", "input": inp,
                      "context": ctx or {"directory": ROOT + "/repo"}})
    return r.get("result", r)

def workers(): return {w["name"]: w for w in tool({"action": "pool.list"})["workers"]}
def spawn_of(title): return [s for s in spawns if s[1].get("title") == title]

call("describe", {}); call("load", {})
tool({"action": "config.set", "threads": 1,
      "models": {"worker": "prov/default-worker", "reviewer": "prov/reviewer-1"}})
# pre-existing beta with stale assignment
tool({"action": "pool.add", "name": "beta", "model": "prov/old-model",
      "agent": "old-agent", "worktree": False, "spawn": False})
r = tool({"action": "workflow.agent", "name": "alpha", "prompt": "TASK-A", "worktree": False},
         {"directory": ROOT + "/repo", "sessionID": "parent-0"})
check("alpha running", r["worker"]["state"] == "running", r)
# R4: queue beta with new model/agent/parent
r = tool({"action": "workflow.agent", "name": "beta", "prompt": "TASK-B-original",
          "model": "prov/new-model", "agent": "new-agent", "worktree": False},
         {"directory": ROOT + "/repo", "sessionID": "parent-1"})
check("beta queued with its model/agent recorded",
      r["worker"]["state"] == "queued" and r["worker"]["model"] == "prov/new-model"
      and r["worker"]["agent"] == "new-agent", r["worker"])
# R3: same-name dispatch over the queued task must error, original kept
r = tool({"action": "workflow.agent", "name": "beta", "prompt": "TASK-C-overwrite",
          "model": "prov/model-c", "worktree": False},
         {"directory": ROOT + "/repo", "sessionID": "parent-2"})
w = workers()["beta"]
check("R3 same-name queued dispatch rejected", "error" in r and "queued" in str(r), r)
check("R3 original queued task preserved",
      w["state"] == "queued" and w["task"] == "TASK-B-original"
      and w["model"] == "prov/new-model", w)
# R3 in a parallel wave: duplicate queued name errors per-task, wave continues
r = tool({"action": "workflow.parallel", "tasks": [
    {"name": "beta", "prompt": "TASK-D-overwrite", "worktree": False},
    {"name": "delta", "prompt": "TASK-delta", "worktree": False}]},
    {"directory": ROOT + "/repo", "sessionID": "parent-1"})
res = {x["name"]: x for x in r["results"]}
check("R3 parallel duplicate queued name errors, sibling queues",
      res["beta"]["state"] == "error" and res["delta"]["state"] == "queued", r["results"])
check("R3 beta still original after wave", workers()["beta"]["task"] == "TASK-B-original")
# R4+R5: alpha completes (no worker-done event) -> pool.list settles it,
# beta promotes under its own parent/model/agent
status["ses_1"] = "done"
w = workers()
check("R5 alpha done in pool.list + state file",
      w["alpha"]["state"] == "done"
      and [x["state"] for x in json.load(open(ROOT + "/swarm.json"))["workers"]
           if x["name"] == "alpha"] == ["done"], w["alpha"])
bs = spawn_of("swarm-beta")
check("R4 beta promoted with queued model/agent/parent/prompt",
      len(bs) == 1 and bs[0][1].get("model") == "prov/new-model"
      and bs[0][1].get("agent") == "new-agent"
      and bs[0][1].get("parentSessionID") == "parent-1"
      and bs[0][1]["prompt"].startswith("TASK-B-original"), bs)
# R5: beta completes, host job table lost -> status idle must settle
status[w["beta"]["sessionID"]] = "idle"
check("R5 idle host session settles done", workers()["beta"]["state"] == "done")
# delta promotes next; queued role allocation survives a config change
w = workers()
check("delta promoted after beta", w["delta"]["state"] == "running", w["delta"])
status[w["delta"]["sessionID"]] = "done"; workers()
tool({"action": "config.set", "threads": 1})
r = tool({"action": "workflow.agent", "name": "alpha", "prompt": "TASK-A2", "worktree": False},
         {"directory": ROOT + "/repo", "sessionID": "parent-0"})
tool({"action": "workflow.agent", "name": "beta", "prompt": "review the diff",
      "role": "reviewer", "worktree": False},
     {"directory": ROOT + "/repo", "sessionID": "parent-9"})
tool({"action": "config.set", "models": {"reviewer": "prov/reviewer-2"}})
status[r["worker"]["sessionID"]] = "done"
w = workers()
bs = spawn_of("swarm-beta")[-1]
check("R4 queued role allocation kept (reviewer-1, parent-9)",
      bs[1].get("model") == "prov/reviewer-1"
      and bs[1].get("parentSessionID") == "parent-9", bs)
status[w["beta"]["sessionID"]] = "done"; workers()
# R5: worker-done event arriving before sessionID is recorded, then
# redelivered after dispatch (duplicate board text) still settles
next_sid = f"ses_{seq[0] + 1}"
ev = {"type": "board.message", "kind": "worker-done", "channel": "swarm",
      "text": f"worker {next_sid} done",
      "meta": {"to": "coordinator", "sessionID": next_sid, "state": "done", "output": "final text"}}
call("emit_event", {"event": ev})
r = tool({"action": "workflow.agent", "name": "gamma", "prompt": "TASK-G", "worktree": False},
         {"directory": ROOT + "/repo", "sessionID": "parent-3"})
check("R5 early worker-done settles at spawn record",
      r["worker"]["sessionID"] == next_sid and r["worker"]["state"] == "done", r["worker"])
call("emit_event", {"event": ev})  # redelivery: no crash, stays done
check("R5 redelivered worker-done stays done", workers()["gamma"]["state"] == "done")
# kill a queued worker, then the name can be dispatched again
r = tool({"action": "workflow.agent", "name": "alpha", "prompt": "TASK-A3", "worktree": False},
         {"directory": ROOT + "/repo", "sessionID": "parent-0"})
tool({"action": "workflow.agent", "name": "beta", "prompt": "TASK-B-queued", "worktree": False},
     {"directory": ROOT + "/repo", "sessionID": "parent-1"})
check("beta queued again", workers()["beta"]["state"] == "queued")
tool({"action": "pool.kill", "name": "beta"})
r = tool({"action": "workflow.agent", "name": "beta", "prompt": "TASK-B-after-kill",
          "worktree": False}, {"directory": ROOT + "/repo", "sessionID": "parent-1"})
check("killed queued name redispatchable",
      r["worker"]["state"] == "queued" and r["worker"]["task"] == "TASK-B-after-kill", r)
status[r["worker"].get("sessionID") or ""] = "done"
status[workers()["alpha"]["sessionID"]] = "done"
w = workers()
check("beta promoted after kill+redispatch", w["beta"]["state"] == "running", w["beta"])
status[w["beta"]["sessionID"]] = "done"; workers()
# R5: zombie pid (finished, parent has not reaped) is not "running".
# Seed a worker record pointing at our zombie child; the server is not
# its parent, so this is the panel/restarted-server view.
zombie = subprocess.Popen(["true"]); time.sleep(0.3)
open(ROOT + "/zomb.log", "w").write("final text\n")
st = json.load(open(ROOT + "/swarm.json"))
st["workers"].append({
    "name": "zomb", "role": "worker", "model": "", "modelRule": "", "tier": "",
    "taskKind": "code", "agent": "", "state": "running", "pid": zombie.pid,
    "sessionID": "", "worktree": ROOT + "/repo", "branch": "", "repo": ROOT + "/repo",
    "task": "TASK-Z", "outputTail": "", "exitCode": None,
    "logPath": ROOT + "/zomb.log", "createdAt": 1, "updatedAt": 1,
    "startedAt": 1, "finishedAt": None, "killRequested": False,
    "allocations": [], "isolation": "shared", "landStatus": "",
    "committedSha": "", "landedSha": "", "queuedOrder": 0})
json.dump(st, open(ROOT + "/swarm.json", "w"))
check("R5 zombie pid settles done", workers()["zomb"]["state"] == "done")
zombie.wait()
# Legacy queued record (pre-fix state: no queuedInput/parent) promotes
st = json.load(open(ROOT + "/swarm.json"))
for x in st["workers"]:
    if x["name"] == "gamma":
        x.update(state="queued", task="TASK-legacy", queuedOrder=999,
                 sessionID="", pid=None)
        x.pop("queuedInput", None); x.pop("queuedParentSessionID", None)
json.dump(st, open(ROOT + "/swarm.json", "w"))
w = workers()
check("legacy queued record promotes", w["gamma"]["state"] == "running", w["gamma"])

p.kill()
print("FAILURES:", failures if failures else "none")
sys.exit(1 if failures else 0)
