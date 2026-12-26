# Regression (swarm improvement list, 2026-12-26):
# pool-full queue + promotion on land auto-retire, retired-name
# auto-increment, land retired branch, ignoreUntracked/stash,
# land verify+auto-retire cleanup, UTF-8-safe commit subject,
# interrupt/retry same worktree, worktree kept until land,
# board sinceSeq cursor + dedupeKey, land-all conflict precheck.
# Build plugins/swarm server first, then run; all PASS.
# Mock host only, local dirs only, no network.
# SWARM_CHECK_ROOT overrides the scratch dir (default /tmp/...).
import subprocess, json, os, select, shutil, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
SERVER = os.environ.get("SWARM_SERVER", os.path.join(HERE, "..", "plugins", "swarm", "server"))
ROOT = os.environ.get("SWARM_CHECK_ROOT", "/tmp/swarm-land-queue-check")
shutil.rmtree(ROOT, ignore_errors=True)
os.makedirs(ROOT + "/repo"); os.makedirs(ROOT + "/home")
failures = []

def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label + ((" :: " + str(detail)[:400]) if detail and not cond else ""))
    if not cond: failures.append(label)

def git(cwd, *args):
    return subprocess.run(["git", "-C", cwd] + list(args), capture_output=True, text=True)

repo = ROOT + "/repo"
git(repo, "init", "-b", "main")
open(repo + "/base.txt", "w").write("base\n")
git(repo, "add", "-A")
git(repo, "-c", "user.name=t", "-c", "user.email=t@localhost", "commit", "-m", "base")

env = dict(os.environ, OPENCODE_SWARM_STATE=ROOT + "/swarm.json",
           CXU_LANG_STORE=ROOT + "/cxu-lang.json",
           HOME=ROOT + "/home", OPENCODE_SWARM_QUOTA_HOST="0")
p = subprocess.Popen([SERVER], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)
buf = b""; spawns = []; status = {}; seq = [0]; _id = [0]

def readline():
    global buf
    while b"\n" not in buf:
        r, _, _ = select.select([p.stdout], [], [], 20)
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
            elif meth == "session.abort":
                status[par.get("sessionID")] = "idle"
                res = {"ok": True}
            else:
                res = {"ok": True}
            send({"reverse_id": msg.get("reverse_id"), "result": res}); continue
        if msg.get("id") == i: return msg

def tool(inp, ctx=None):
    r = call("tool", {"name": "swarm", "input": inp,
                      "context": ctx or {"directory": repo}})
    return r.get("result", r)

def workers(): return {w["name"]: w for w in tool({"action": "pool.list"})["workers"]}
def land(name, **kw):
    r = tool(dict({"action": "pool.land", "name": name}, **kw))
    return (r.get("results") or [r])[0], r
def done(name):
    w = workers()[name]; status[w["sessionID"]] = "done"
    call("emit_event", {"event": {
        "type": "board.message", "kind": "worker-done", "channel": "swarm",
        "text": f"worker {w['sessionID']} done",
        "meta": {"to": "coordinator", "sessionID": w["sessionID"],
                 "state": "done", "taskRunId": w.get("taskRunId")}}})
    return workers()[name]
def write(path, text): open(path, "w").write(text)

call("describe", {}); call("load", {})
tool({"action": "config.set", "maxWorkers": 2, "threads": 0})

# ---- pool full queues, land auto-retire promotes ----
r = tool({"action": "pool.add", "name": "w1", "prompt": "TASK-1"})
check("w1 running", r["worker"]["state"] == "running", r)
r = tool({"action": "pool.add", "name": "w2", "prompt": "TASK-2"})
check("w2 running", r["worker"]["state"] == "running", r)
zh = "修复中文提交信息乱码问题" * 10
r = tool({"action": "pool.add", "name": "w3", "prompt": zh})
check("pool full queues pending-pool, not error",
      r["worker"]["state"] == "queued" and r["worker"]["isolation"] == "pending-pool", r)
r = tool({"action": "pool.add", "name": "w4", "prompt": "X", "queue": False})
check("queue:false still errors pool full", "error" in r and "pool is full" in str(r), r)
w1 = workers()["w1"]; write(w1["worktree"] + "/one.txt", "one\n"); done("w1")
res, _ = land("w1")
check("land verified+auto-retire+cleanup",
      res.get("landed") is True and res.get("verified") is True
      and res.get("retired") is True and res.get("worktreeRemoved") is True
      and res.get("branchDeleted") is True
      and os.path.exists(repo + "/one.txt")
      and not os.path.exists(w1["worktree"])
      and git(repo, "branch", "--list", "swarm/w1").stdout.strip() == "", res)
# promotion may be claimed by the scheduler's async promoter
# (state "creating" while git worktree add runs) instead of
# land's synchronous promote: poll for the settled state
# rather than asserting it in the same instant -- under load
# the creating window is seconds and this flaked.
w3 = workers()["w3"]
deadline = time.time() + 60
while w3["state"] == "creating" and time.time() < deadline:
    time.sleep(0.5); w3 = workers()["w3"]
check("pending promoted after land freed pool slot",
      w3["state"] == "running" and os.path.isdir(w3["worktree"]), w3)

# ---- retired name auto-increments ----
tool({"action": "config.set", "maxWorkers": 8})
r = tool({"action": "workflow.agent", "name": "w1", "prompt": "TASK-1b"})
check("retired name increments to w1-2",
      r["worker"]["name"] == "w1-2" and r["worker"].get("requestedName") == "w1"
      and r["worker"]["state"] == "running", r)

# ---- interrupt / retry same worktree ----
w2 = workers()["w2"]; write(w2["worktree"] + "/partial.txt", "partial\n")
r = tool({"action": "pool.interrupt", "name": "w2"})
check("interrupt keeps worktree+changes",
      r["worker"]["state"] == "killed" and r["worker"].get("interrupted") is True
      and os.path.exists(w2["worktree"] + "/partial.txt"), r)
r = tool({"action": "pool.retry", "name": "w2", "prompt": "RETRY-TASK"})
check("retry same worktree, changes kept",
      r["worker"]["state"] == "running" and r["worker"]["worktree"] == w2["worktree"]
      and os.path.exists(w2["worktree"] + "/partial.txt")
      and any("RETRY-TASK" in par.get("prompt", "") for _, par in spawns), r)
done("w2"); res, _ = land("w2")
check("retried work lands incl partial", res.get("landed") is True
      and os.path.exists(repo + "/partial.txt"), res)

# ---- UTF-8 commit subject ----
w3 = workers()["w3"]; write(w3["worktree"] + "/zh.txt", "zh\n"); done("w3")
res, _ = land("w3")
log = subprocess.run(["git", "-C", repo, "log", "--format=%s"],
                     capture_output=True).stdout
try:
    subjects = log.decode("utf-8", "strict")
    utf8_ok = "修复中文" in subjects and "�" not in subjects
except UnicodeDecodeError:
    utf8_ok = False
check("Chinese commit subject UTF-8 safe", res.get("landed") is True and utf8_ok,
      log[:300])

# ---- board since + dedupe ----
r1 = tool({"action": "board.post", "text": "note-1", "dedupeKey": "k1"})
r2 = tool({"action": "board.post", "text": "note-1", "dedupeKey": "k1"})
check("dedupeKey post idempotent",
      r1["seq"] == r2["seq"] and r2.get("duplicate") is True, (r1, r2))
lst = tool({"action": "board.list", "sinceSeq": r1["seq"]})
check("sinceSeq excludes seen", all(e["seq"] > r1["seq"] for e in lst["entries"]), lst)
tool({"action": "board.post", "text": "note-2", "dedupeKey": "k2"})
lst2 = tool({"action": "board.list", "sinceSeq": lst["nextSince"]})
check("since cursor returns only new",
      [e["text"] for e in lst2["entries"]] == ["note-2"], lst2)
r = tool({"action": "board.post", "text": "note-3", "dedupeKey": "k3",
          "meta": "not-an-object"})
check("dedupeKey with non-object meta refused, meta not dropped",
      "error" in r and "meta" in str(r), r)

# ---- land retired branch; dirty worktree kept until land ----
tool({"action": "pool.add", "name": "r1", "spawn": False})
r1w = workers()["r1"]; write(r1w["worktree"] + "/r1.txt", "r1\n")
tool({"action": "pool.retire", "name": "r1"})
res, _ = land("r1")
check("retired branch lands", res.get("landed") is True
      and os.path.exists(repo + "/r1.txt"), res)
tool({"action": "pool.add", "name": "r2", "spawn": False})
r2w = workers()["r2"]; write(r2w["worktree"] + "/r2.txt", "r2\n")
r = tool({"action": "pool.retire", "name": "r2", "removeWorktree": True})
check("dirty unlanded worktree kept on retire",
      "kept" in r.get("warning", "") and os.path.exists(r2w["worktree"] + "/r2.txt"), r)
res, _ = land("r2")
check("kept worktree then lands+cleans", res.get("landed") is True
      and os.path.exists(repo + "/r2.txt") and not os.path.exists(r2w["worktree"]), res)
res, _ = land("r2")
check("re-land idempotent alreadyLanded", res.get("alreadyLanded") is True, res)

# ---- landed cleanup completion: autoRetire:false keeps
# worker+worktree+branch; post-land edits block retire
# removal; re-land finishes cleanup once clean ----
tool({"action": "pool.add", "name": "c1", "prompt": "C1"})
c1 = workers()["c1"]; write(c1["worktree"] + "/c1.txt", "c1\n"); done("c1")
res, _ = land("c1", autoRetire=False)
check("land autoRetire:false keeps worker/worktree/branch",
      res.get("landed") is True and res.get("retired") is not True
      and os.path.isdir(c1["worktree"])
      and git(repo, "branch", "--list", "swarm/c1").stdout.strip() != "", res)
write(c1["worktree"] + "/post-land.txt", "unlanded\n")
r = tool({"action": "pool.retire", "name": "c1", "removeWorktree": True})
check("post-land dirty worktree kept on retire",
      "kept" in r.get("warning", "")
      and os.path.exists(c1["worktree"] + "/post-land.txt"), r)
os.remove(c1["worktree"] + "/post-land.txt")
res, _ = land("c1")
check("re-land finishes verified cleanup",
      res.get("alreadyLanded") is True and res.get("verified") is True
      and res.get("worktreeRemoved") is True
      and res.get("branchDeleted") is True
      and not os.path.exists(c1["worktree"])
      and git(repo, "branch", "--list", "swarm/c1").stdout.strip() == "", res)

# ---- ignoreUntracked / stash ----
tool({"action": "pool.add", "name": "s1", "prompt": "S1"})
s1 = workers()["s1"]; write(s1["worktree"] + "/s1.txt", "s1\n"); done("s1")
write(repo + "/junk.txt", "junk\n")
res, _ = land("s1")
check("untracked main dirt blocks land by default",
      res.get("landed") is not True and "dirty" in str(res), res)
res, _ = land("s1", ignoreUntracked=True)
check("ignoreUntracked lands, junk kept", res.get("landed") is True
      and os.path.exists(repo + "/junk.txt") and os.path.exists(repo + "/s1.txt"), res)
tool({"action": "pool.add", "name": "s2", "prompt": "S2"})
s2 = workers()["s2"]; write(s2["worktree"] + "/s2.txt", "s2\n"); done("s2")
write(repo + "/base.txt", "base\nlocal edit\n"); write(repo + "/junk2.txt", "j2\n")
res, _ = land("s2", stash=True)
check("stash lands and restores local dirt",
      res.get("landed") is True and res.get("stashRestored") is True
      and open(repo + "/base.txt").read() == "base\nlocal edit\n"
      and os.path.exists(repo + "/junk2.txt") and os.path.exists(repo + "/s2.txt"), res)
git(repo, "checkout", "--", "base.txt")
os.remove(repo + "/junk.txt"); os.remove(repo + "/junk2.txt")

# ---- land all precheck: worker-vs-worker conflict ----
for nm, content in [("a1", "A1\n"), ("a2", "A2\n")]:
    tool({"action": "pool.add", "name": nm, "prompt": nm.upper()})
    w = workers()[nm]; write(w["worktree"] + "/conflict.txt", content); done(nm)
r = tool({"action": "pool.land", "all": True})
check("land all precheck blocks batch, main untouched",
      r.get("precheckBlocked") is True and r.get("landed") == 0
      and not os.path.exists(repo + "/conflict.txt")
      and workers()["a1"]["state"] == "done", r)
check("precheck names conflict files",
      any(e.get("precheck") == "conflict" and "conflict.txt" in e.get("conflictFiles", [])
          for e in r.get("precheck", [])), r.get("precheck"))
r = tool({"action": "pool.land", "all": True, "partial": True})
check("partial lands clean, skips conflicting, worktree kept",
      r.get("landed") == 1 and os.path.exists(repo + "/conflict.txt")
      and os.path.isdir(workers()["a2"]["worktree"]), r)


# ---- gates: review/test required, evidence, classification,
# same reviewer, loop cap, stale approve ----
tool({"action": "config.set", "gates": {"requireReview": True,
      "requireTest": True, "maxRounds": 2}})
def gate(name, g, status, **kw):
    return tool(dict({"action": "pool.gate", "name": name, "gate": g,
                      "status": status}, **kw))
tool({"action": "pool.add", "name": "g1", "prompt": "G1"})
g1 = workers()["g1"]; write(g1["worktree"] + "/g1.txt", "g1\n"); done("g1")
check("gates pending on new run",
      workers()["g1"]["gates"]["review"]["status"] == "pending"
      and workers()["g1"]["gates"]["test"]["status"] == "pending", workers()["g1"]["gates"])
res, _ = land("g1")
check("land blocked by pending gates", res.get("landed") is not True
      and "blocked by gate" in str(res), res)
r = gate("g1", "test", "failed", by="alice")
check("fail without evidence refused", "error" in r and "evidence" in str(r), r)
r = gate("g1", "test", "failed", by="alice", evidence="assert x==1 failed")
check("test fail without classification refused",
      "error" in r and "classification" in str(r), r)
r = gate("g1", "test", "changes-requested", by="alice",
         file="g1.txt", line=1, evidence="expected g1 got empty",
         classification="product-error")
check("changes with precise evidence recorded",
      r.get("ok") is True and r["worker"]["gates"]["test"]["rounds"] == 1
      and r["worker"]["gates"]["test"]["classification"] == "product-error", r)
r = gate("g1", "test", "passed", by="bob")
check("different reviewer refused (same reviewer re-review)",
      "error" in r and "alice" in str(r), r)
r = tool({"action": "pool.retry", "name": "g1", "prompt": "G1 fix"})
check("retry clears approve, keeps reviewer/rounds",
      r["worker"]["gates"]["test"]["status"] == "pending"
      and r["worker"]["gates"]["test"]["by"] == "alice"
      and r["worker"]["gates"]["test"]["rounds"] == 1, r)
done("g1")
r = gate("g1", "test", "passed", by="alice")
check("same reviewer passes after fix", r.get("ok") is True, r)
glst = tool({"action": "board.list", "kind": "gate", "limit": 50})
gpass = [e for e in glst["entries"]
         if e.get("meta", {}).get("worker") == "g1"
         and e.get("meta", {}).get("status") == "passed"]
check("gate pass board entry carries no stale failure evidence",
      bool(gpass) and gpass[-1]["meta"].get("classification") == ""
      and gpass[-1]["meta"].get("evidence") == ""
      and "product-error" not in gpass[-1]["text"], gpass[-1:] )
gate("g1", "review", "passed", by="alice")
res, _ = land("g1")
check("land after gates passed", res.get("landed") is True
      and os.path.exists(repo + "/g1.txt"), res)
# loop cap: 2 rounds then same reviewer refused, change reviewer ok
tool({"action": "pool.add", "name": "g2", "prompt": "G2"})
g2 = workers()["g2"]; write(g2["worktree"] + "/g2.txt", "g2\n"); done("g2")
for i in range(2):
    gate("g2", "test", "failed", by="alice", evidence=f"flake {i}",
         classification="test-error")
r = gate("g2", "test", "passed", by="alice")
check("loop cap refuses same reviewer", "error" in r and "loop cap" in str(r), r)
r = gate("g2", "test", "pending", by="bob")
check("pending reset keeps reviewer of record",
      r.get("ok") is True
      and r["worker"]["gates"]["test"]["by"] == "alice", r)
r = gate("g2", "test", "passed", by="bob")
check("loop cap allows change of reviewer", r.get("ok") is True, r)
gate("g2", "review", "passed", by="bob")
res, _ = land("g2")
check("land g2 after reviewer change", res.get("landed") is True, res)
# new changes clear old approve (stale)
tool({"action": "pool.add", "name": "g3", "prompt": "G3"})
g3 = workers()["g3"]; write(g3["worktree"] + "/g3.txt", "g3\n"); done("g3")
gate("g3", "test", "passed", by="alice"); gate("g3", "review", "passed", by="alice")
write(g3["worktree"] + "/g3b.txt", "new changes\n")
res, _ = land("g3")
check("new changes after approve block land (stale approve)",
      res.get("landed") is not True and "stale-approve" in str(res), res)
gate("g3", "test", "passed", by="alice"); gate("g3", "review", "passed", by="alice")
res, _ = land("g3")
check("re-review then land new changes", res.get("landed") is True
      and os.path.exists(repo + "/g3b.txt"), res)
res, _ = land("g3", target="HEAD", push=True)
check("alreadyLanded rejects HEAD target (no push of HEAD)",
      res.get("landed") is not True and "invalid land target" in str(res), res)
res, _ = land("g3", target="main~0")
check("alreadyLanded rejects rev target, not a branch",
      res.get("landed") is not True and "invalid land target" in str(res), res)
# a tag is format-valid but not a local branch: checkout would
# detach HEAD and the merge would land on no branch
git(repo, "tag", "v-land", "main")
res, _ = land("g3", target="v-land", push=True)
check("alreadyLanded rejects tag target (not a local branch)",
      res.get("landed") is not True
      and "not an existing local branch" in str(res), res)
tool({"action": "config.set", "gates": {"requireReview": False,
      "requireTest": False}})

# ---- i18n: cxu-lang.json zh, fallback en ----
write(ROOT + "/cxu-lang.json", json.dumps({"locale": "zh"}))
time.sleep(0.4)
lst = tool({"action": "pool.list"})
check("zh locale from cxu-lang.json, stateLabel Chinese",
      lst.get("locale") == "zh"
      and any(w.get("stateLabel") == "已退役" for w in lst["workers"]), lst.get("locale"))
write(ROOT + "/cxu-lang.json", json.dumps({"locale": "ja"}))
time.sleep(0.4)
lst = tool({"action": "pool.list"})
check("missing pack falls back to English labels",
      lst.get("locale") == "ja"
      and any(w.get("stateLabel") == "retired" for w in lst["workers"]), lst.get("locale"))
write(ROOT + "/cxu-lang.json", json.dumps({"locale": "zh-TW"}))
time.sleep(0.4)
lst = tool({"action": "pool.list"})
check("zh-TW falls back to zh pack",
      any(w.get("stateLabel") == "已退役" for w in lst["workers"]), lst.get("locale"))

# ---- pending dispatch via message alias keeps its task ----
tool({"action": "config.set", "maxWorkers": 2})
r = tool({"action": "workflow.agent", "name": "m1", "message": "MSG-TASK"})
check("message-alias dispatch queues pending with task stored",
      r["worker"]["state"] == "queued"
      and r["worker"]["isolation"] == "pending-pool"
      and r["worker"].get("task") == "MSG-TASK", r)
tool({"action": "pool.retire", "name": "a2"})
m1 = workers()["m1"]
check("message-alias pending promotes and starts its task",
      m1["state"] == "running"
      and any("MSG-TASK" in par.get("prompt", "") for _, par in spawns), m1)

# ---- panel edit while pending-pool survives promotion ----
# (allocation applied at creation; promotion must not
# re-allocate from the stored dispatch and lose the pick)
r = tool({"action": "workflow.agent", "name": "p1", "prompt": "P1-TASK",
          "model": "prov/a"})
check("p1 queues pending-pool", r["worker"]["state"] == "queued"
      and r["worker"]["isolation"] == "pending-pool", r)
state = json.load(open(ROOT + "/swarm.json"))
for w in state["workers"]:
    if w["name"] == "p1":
        w["model"] = "prov/b"; w["modelSource"] = "panel"
        w["modelRule"] = "explicit"
json.dump(state, open(ROOT + "/swarm.json", "w"))
check("panel pick recorded on pending worker",
      workers()["p1"]["model"] == "prov/b", workers()["p1"])
tool({"action": "pool.retire", "name": "w1-2"})
p1 = workers()["p1"]
check("pending promotion keeps panel model pick",
      p1["state"] == "running" and p1["model"] == "prov/b"
      and any("P1-TASK" in par.get("prompt", "")
              and par.get("model") == "prov/b" for _, par in spawns), p1)

# ---- human panel in a worker session is not nested dispatch ----
m1 = workers()["m1"]
r = tool({"action": "config.set", "maxWorkers": 2},
         ctx={"directory": repo, "sessionID": m1["sessionID"]})
check("worker agent config.set refused (nested dispatch)",
      "error" in r and "nested" in str(r), r)
r = tool({"action": "config.set", "maxWorkers": 2},
         ctx={"directory": repo, "sessionID": m1["sessionID"],
              "panel": True})
check("human panel config.set allowed from worker session",
      r.get("ok") is True, r)

# ---- gate pass approves current branch tip, not stale committedSha ----
# manual commit after the done auto-commit advances the tip past
# committedSha; passing the gate then must approve that tip, so
# the first land succeeds instead of stale-approve.
tool({"action": "config.set", "maxWorkers": 100,
      "gates": {"requireReview": True}})
r = tool({"action": "pool.add", "name": "g4", "prompt": "G4"})
g4 = workers()["g4"]; write(g4["worktree"] + "/g4.txt", "g4\n"); done("g4")
g4 = workers()["g4"]
check("g4 auto-committed on done", g4.get("committedSha"), g4)
write(g4["worktree"] + "/g4b.txt", "manual\n")
git(g4["worktree"], "add", "-A")
git(g4["worktree"], "-c", "user.name=t", "-c", "user.email=t@localhost",
    "commit", "-m", "manual after auto")
gate("g4", "review", "passed", by="alice")
res, _ = land("g4")
check("gate pass after manual commit lands first try",
      res.get("landed") is True and os.path.exists(repo + "/g4b.txt"), res)
tool({"action": "config.set", "gates": {"requireReview": False}})

# ---- pending-pool relative repo/worktreePath absolutized at dispatch ----
# promotion may run in another process/cwd; stored relative paths
# must already be absolute in queuedInput.
repo2 = ROOT + "/repo2"; os.makedirs(repo2)
git(repo2, "init", "-b", "main"); write(repo2 + "/base.txt", "base\n")
git(repo2, "add", "-A")
git(repo2, "-c", "user.name=t", "-c", "user.email=t@localhost",
    "commit", "-m", "base")
tool({"action": "config.set", "maxWorkers": 1})
r = tool({"action": "pool.add", "name": "rel1", "prompt": "REL",
          "repo": os.path.relpath(repo2),
          "worktreePath": os.path.relpath(ROOT + "/rel-wt")})
check("rel1 queues pending-pool", r["worker"]["state"] == "queued"
      and r["worker"]["isolation"] == "pending-pool", r)
state = json.load(open(ROOT + "/swarm.json"))
rel_q = [w for w in state["workers"] if w["name"] == "rel1"][0]["queuedInput"]
check("pending queuedInput paths absolute",
      os.path.isabs(rel_q.get("repo", ""))
      and os.path.isabs(rel_q.get("worktreePath", ""))
      and os.path.isabs(rel_q.get("directory", "")), rel_q)
tool({"action": "config.set", "maxWorkers": 100})
rel1 = workers()["rel1"]
check("pending relative dispatch promotes into intended repo/worktree",
      rel1["state"] == "running" and rel1["repo"] == repo2
      and rel1["worktree"] == ROOT + "/rel-wt"
      and os.path.isdir(ROOT + "/rel-wt"), rel1)

# ---- alreadyLanded is per-target ----
# g4 landed into main and its branch was cleaned up: naming a
# different target must error, not report landed:true while
# that target lacks the work. A kept branch (autoRetire:false)
# re-lands into the other target as a fresh merge.
root_sha = git(repo, "rev-list", "--max-parents=0", "HEAD").stdout.strip()
git(repo, "branch", "-f", "other-target", root_sha)
res, _ = land("g4", target="other-target")
check("re-land into other target with branch gone errors, not false landed",
      res.get("landed") is not True and "error" in str(res)
      and git(repo, "cat-file", "-e", "other-target:g4.txt").returncode != 0,
      res)
tool({"action": "pool.add", "name": "t1", "prompt": "T1"})
t1 = workers()["t1"]; write(t1["worktree"] + "/t1.txt", "t1\n"); done("t1")
res, _ = land("t1", autoRetire=False)
check("t1 landed into main, branch kept",
      res.get("landed") is True and res.get("target") in (None, "main")
      and os.path.exists(repo + "/t1.txt"), res)
res, _ = land("t1", target="other-target")
check("re-land kept branch into other target merges there",
      res.get("landed") is True and res.get("alreadyLanded") is not True
      and git(repo, "cat-file", "-e", "other-target:t1.txt").returncode == 0,
      res)
git(repo, "checkout", "main")
res, _ = land("t1", target="other-target")
check("re-land into same other target is alreadyLanded",
      res.get("alreadyLanded") is True, res)

# land all:true + target selects per-target too: t2 landed
# into main (branch kept) is unlanded for other2, not
# silently skipped with total:0
tool({"action": "pool.add", "name": "t2", "prompt": "T2"},
     {"directory": repo, "sessionID": "ses_t2"})
t2 = workers()["t2"]; write(t2["worktree"] + "/t2.txt", "t2\n"); done("t2")
res, _ = land("t2", autoRetire=False)
check("t2 landed into main, branch kept", res.get("landed") is True, res)
git(repo, "branch", "-f", "other2", root_sha)
r = tool({"action": "pool.land", "all": True, "target": "other2",
          "autoRetire": False},
         {"directory": repo, "sessionID": "ses_t2"})
t2res = [x for x in r.get("results", []) if x.get("name") == "t2"]
check("land all+target re-lands worker landed into another branch",
      t2res and t2res[0].get("landed") is True
      and git(repo, "cat-file", "-e", "other2:t2.txt").returncode == 0, t2res)
git(repo, "checkout", "main")

# ---- round-18: blank paths, reuse mismatch, land all+force,
# empty names, gate label for required-but-unrecorded ----
r = tool({"action": "pool.add", "name": "blank1", "prompt": "B1",
          "repo": "", "worktreePath": "", "baseRef": ""})
blank1 = r.get("worker") or {}
check("blank repo/worktreePath/baseRef fall back, not cwd",
      blank1.get("repo") == repo
      and blank1.get("worktree") not in ("", os.getcwd())
      and os.path.isdir(blank1.get("worktree", "")), r)
r = tool({"action": "workflow.agent", "name": "blank1", "prompt": "X",
          "repo": repo2})
check("reuse with explicit different repo refused, not silent",
      "error" in r and "already exists with repo" in str(r), r)
r = tool({"action": "pool.land", "names": []})
check("land names:[] errors, not silent ok total 0",
      "error" in r and "at least one" in str(r), r)
tool({"action": "pool.add", "name": "e1", "prompt": "E1"})
e1 = workers()["e1"]; write(e1["worktree"] + "/e1.txt", "e1\n")
status[e1["sessionID"]] = "error"
check("e1 settled error", workers()["e1"]["state"] == "error", workers()["e1"])
r = tool({"action": "pool.land", "all": True, "force": True,
          "partial": True, "precheck": False})
e1res = [x for x in r.get("results", []) if x.get("name") == "e1"]
check("land all+force includes error worker",
      e1res and e1res[0].get("landed") is True
      and os.path.exists(repo + "/e1.txt"), r)
tool({"action": "pool.add", "name": "g5", "prompt": "G5"})
g5 = workers()["g5"]; write(g5["worktree"] + "/g5.txt", "g5\n"); done("g5")
tool({"action": "config.set", "gates": {"requireReview": True}})
g5 = workers()["g5"]
check("required-but-unrecorded gate labels pending, not off",
      g5["gates"]["review"]["status"] == ""
      and g5["gates"]["review"]["statusLabel"] in ("pending", "待审")
      and g5["gates"]["test"]["statusLabel"] in ("off", "关"), g5["gates"])
tool({"action": "config.set", "gates": {"requireReview": False}})

# ---- pending-pool idle placeholder dispatch fills its task ----
# pool full + spawn:false queues an idle placeholder with no
# task; dispatching that name must fill the stored dispatch,
# not fail queued-conflict over the empty task.
tool({"action": "config.set", "maxWorkers": 1})
r = tool({"action": "pool.add", "name": "idle1", "spawn": False})
check("idle placeholder queues pending-pool with no task",
      r["worker"]["state"] == "queued"
      and r["worker"]["isolation"] == "pending-pool"
      and not r["worker"].get("task"), r)
r = tool({"action": "workflow.agent", "name": "idle1",
          "prompt": "IDLE-FILL-TASK"})
check("dispatch fills pending idle placeholder task",
      "error" not in r and r["worker"]["state"] == "queued"
      and r["worker"].get("task") == "IDLE-FILL-TASK", r)
r = tool({"action": "workflow.agent", "name": "idle1",
          "prompt": "SECOND-TASK"})
check("second dispatch over filled placeholder still conflicts",
      "error" in r and "queued task" in str(r), r)

# ---- round-21: reuse mismatch spellings, kill creating ----
r = tool({"action": "workflow.agent", "name": "blank1", "prompt": "X",
          "worktree": ROOT + "/elsewhere"})
check("reuse with explicit worktree string refused, not silent",
      "error" in r and "already exists with worktree" in str(r), r)
tool({"action": "pool.add", "name": "idle2", "spawn": False})
r = tool({"action": "workflow.agent", "name": "idle2", "prompt": "T",
          "branch": "feature/other"})
check("pending idle dispatch with different branch refused",
      "error" in r and "already exists with branch" in str(r), r)
state = json.load(open(ROOT + "/swarm.json"))
for w in state["workers"]:
    if w["name"] == "blank1":
        w["state"] = "creating"
json.dump(state, open(ROOT + "/swarm.json", "w"))
r = tool({"action": "pool.kill", "name": "blank1"})
check("kill settles a stale creating worker, not stuck creating",
      r.get("worker", {}).get("state") == "killed", r)

# ---- round-23: retire of a queued worker clears its queue ----
r = tool({"action": "pool.retire", "name": "idle1"})
w = workers()["idle1"]
check("retire queued clears queue order/input",
      w["state"] == "retired" and w.get("queuedOrder") == 0
      and not w.get("queuedInput"), w)

# ---- round-24: blank worktree/branch, shared reuse, wave worktree ----
tool({"action": "config.set", "maxWorkers": 100})
r = tool({"action": "pool.add", "name": "blankwt", "spawn": False,
          "worktree": " ", "branch": " "})
bw = r.get("worker") or {}
check("whitespace worktree/branch fall back to defaults, no cwd/space dir",
      bw.get("branch") == "swarm/blankwt"
      and bw.get("worktree", "").endswith("repo-swarm/blankwt")
      and os.path.isdir(bw.get("worktree", "")), r)
os.makedirs(repo + "/sub", exist_ok=True)
r = tool({"action": "pool.add", "name": "shared1", "spawn": False,
          "worktree": False, "repo": repo + "/sub"})
check("shared worker in repo subdir created",
      (r.get("worker") or {}).get("repo") == repo + "/sub", r)
r = tool({"action": "workflow.agent", "name": "shared1", "prompt": "SH1",
          "repo": repo + "/sub"})
check("shared reuse with same subdir not refused as repo mismatch",
      "error" not in r and r["worker"]["state"] == "running", r)
r = tool({"action": "workflow.parallel", "worktree": ROOT + "/wave-wt",
          "tasks": [{"name": "wv1", "prompt": "WV1"},
                    {"name": "wv2", "prompt": "WV2"}]})
wv = workers()
check("wave-level worktree path not shared across tasks",
      wv["wv1"]["worktree"] != wv["wv2"]["worktree"]
      and wv["wv1"]["worktree"] != ROOT + "/wave-wt"
      and wv["wv2"]["worktree"] != ROOT + "/wave-wt"
      and os.path.isdir(wv["wv1"]["worktree"])
      and os.path.isdir(wv["wv2"]["worktree"]), r)


# ---- round-26: post-land new work re-lands, not alreadyLanded ----
r = tool({"action": "pool.add", "name": "reland1", "prompt": "RL1"})
rl = workers()["reland1"]
write(rl["worktree"] + "/rl1.txt", "rl1\n"); done("reland1")
res, _ = land("reland1", autoRetire=False)
check("reland1 first land", res.get("landed") is True
      and os.path.exists(repo + "/rl1.txt"), res)
write(rl["worktree"] + "/rl2.txt", "rl2\n")
git(rl["worktree"], "add", "-A")
git(rl["worktree"], "-c", "user.name=t", "-c", "user.email=t@localhost",
    "commit", "-m", "post-land work")
res, _ = land("reland1", autoRetire=False)
check("post-land commit re-lands as fresh merge",
      res.get("landed") is True and not res.get("alreadyLanded")
      and os.path.exists(repo + "/rl2.txt"), res)
write(rl["worktree"] + "/rl3.txt", "rl3\n")
r = tool({"action": "pool.land", "all": True, "scope": "all",
          "autoRetire": False, "partial": True})
check("land-all selects landed worker with dirty post-land work",
      os.path.exists(repo + "/rl3.txt"), r)

print("FAILURES:", failures if failures else "none")
p.kill()
sys.exit(1 if failures else 0)
