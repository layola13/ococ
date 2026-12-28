# agy-style swarm board panel check (user 2026-12-28):
# Roster/Posts/Message three sections, bee mark, follow/
# filter/zoom/tab/space/enter keys via dialog actions,
# zoom roster detail + range, follow-off state. Mock host
# services dialog_action round-trips like the real TUI.
# Build plugins/swarm first (tui). No network.
import json, os, select, subprocess, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
TUI = os.environ.get(
    "SWARM_TUI", os.path.join(HERE, "..", "plugins", "swarm", "tui"))
failures = []


def check(label, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + label
          + ((" :: " + str(detail)) if detail and not cond else ""))
    if not cond:
        failures.append(label)


tmp = tempfile.mkdtemp()
state_path = os.path.join(tmp, "swarm.json")
now = int(time.time() * 1000)
state = {
    "version": 1, "config": {},
    "workers": [
        {"name": "arch", "role": "architect", "model": "subq-savant-1.4",
         "state": "running", "sessionID": "ses_arch",
         "coordinatorSessionID": "ses_test", "task": "evaluate arch"},
        {"name": "build", "role": "builder", "model": "subq-savant-1.4",
         "state": "idle", "sessionID": "ses_build",
         "coordinatorSessionID": "ses_test", "task": "evaluate build"},
        {"name": "fidelity", "role": "checker", "model": "subq-savant-1.4",
         "state": "killed", "sessionID": "ses_fid",
         "coordinatorSessionID": "ses_test"},
    ],
    "retiredNames": [],
    "board": [
        {"seq": 1, "channel": "swarm", "kind": "post",
         "text": "@arch evaluate the architecture\nsecond line detail",
         "from": "coordinator", "to": "arch", "taskId": "arch",
         "createdAt": now},
        {"seq": 2, "channel": "swarm", "kind": "post",
         "text": "@build evaluate the build", "from": "coordinator",
         "to": "build", "taskId": "build", "createdAt": now},
        {"seq": 3, "channel": "swarm", "kind": "post",
         "text": "[done] arch report ready", "from": "arch",
         "to": "coordinator", "taskId": "arch", "createdAt": now},
    ],
    "schedules": [], "nextSeq": 4,
}
json.dump(state, open(state_path, "w"))
env = dict(os.environ, OPENCODE_SWARM_STATE=state_path)
p = subprocess.Popen([TUI], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                     text=True, bufsize=1, env=env, cwd=tmp)
deadline = time.time() + 30
stage = 0
done = False


def send(obj):
    p.stdin.write(json.dumps(obj) + "\n")
    p.stdin.flush()


def titles(j):
    return [o.get("title", "") for o in j.get("options", [])]


def cats(j):
    return [o.get("category", "") for o in j.get("options", [])]


_buf = b""
def readline():
    global _buf
    while b"\n" not in _buf:
        r, _, _ = select.select([p.stdout], [], [], 1.0)
        if not r:
            return ""
        chunk = os.read(p.stdout.fileno(), 65536)
        if not chunk:
            return ""
        _buf += chunk
    line, _buf = _buf.split(b"\n", 1)
    return line.decode()
ready = json.loads(readline())
check("ready", ready.get("type") == "ready", ready)
send({"type": "dispatch", "id": "swarm", "sessionID": "ses_test"})

while time.time() < deadline and not done:
    line = readline()
    if not line:
        continue
    if not line:
        break
    j = json.loads(line)
    if "reverse_id" in j and "method" in j:
        send({"reverse_id": j["reverse_id"], "result": {}})
    elif j.get("type") == "dialog_clear":
        send({"type": "dialog_result", "seq": j.get("seq"), "value": None})
    elif j.get("type") == "dialog_action_result":
        pass  # clear follows; answered above
    elif j.get("type") == "dialog":
        kind, title = j.get("kind"), j.get("title", "")
        if kind == "alert":
            continue
        if kind == "prompt":
            check("filter prompt", stage == 3, (stage, title))
            stage = 4
            send({"type": "dialog_result", "seq": j["seq"], "value": "arch"})
            continue
        if kind != "select":
            send({"type": "dialog_result", "seq": j["seq"], "value": None})
            continue
        ts, cs = titles(j), cats(j)
        binds = [a.get("bind") for a in j.get("actions", [])]
        if stage == 0:
            check("board title follow on",
                  title.startswith('Swarm board "swarm" · 3 posts')
                  and "[follow: on]" in title, title)
            check("bee mark rows", any("swarm" in t and "▄" in t for t in ts), ts[:4])
            check("roster section", any("Roster" in c and "2 members" in c
                                        and "1 waiting" in c
                                        and "all on subq-savant-1.4" in c
                                        for c in cs), cs)
            check("roster working+waiting",
                  any("arch" in t and "running" in t for t in ts)
                  and any("build" in t and "idle" in t for t in ts), ts)
            check("killed listed", any("killed (1): fidelity" in t for t in ts), ts)
            check("posts section", any("Posts" in c and "3 total" in c for c in cs), cs)
            check("post rows", any("#3" in t and "[done] arch" in t for t in ts), ts)
            check("message section", any("Message" in c and "#3" in c for c in cs), cs)
            check("key binds", binds == ["tab", "space", "p", "f", "z"], binds)
            stage = 1
            send({"type": "dialog_action", "seq": j["seq"], "index": 4,
                  "selected": j.get("currentIndex")})
        elif stage == 1:
            check("zoom range in title", "of 2" in title, title)
            descs = [o.get("description", "") for o in j.get("options", [])]
            check("zoom roster detail",
                  any("role architect" in d and "model subq-savant-1.4" in d
                      and "conversation ses_arch" in d for d in descs), descs)
            stage = 2
            send({"type": "dialog_action", "seq": j["seq"], "index": 3,
                  "selected": j.get("currentIndex")})
        elif stage == 2:
            check("follow off", "[follow: off]" in title, title)
            stage = 3
            send({"type": "dialog_action", "seq": j["seq"], "index": 2,
                  "selected": j.get("currentIndex")})
        elif stage == 4:
            check("filter applied", "filter: arch" in title
                  and "2 posts" in title, title)
            stage = 5
            send({"type": "dialog_action", "seq": j["seq"], "index": 0,
                  "selected": j.get("currentIndex")})
        elif stage == 5:
            stage = 6
            send({"type": "dialog_action", "seq": j["seq"], "index": 1,
                  "selected": j.get("currentIndex")})
        elif stage == 6:
            # enter on a post hides the message section
            idx = [i for i, t in enumerate(ts) if "#3" in t][0]
            stage = 7
            send({"type": "dialog_result", "seq": j["seq"],
                  "value": {"index": idx, "filter": ""}})
        elif stage == 7:
            check("enter hides message",
                  not any("Message" in c for c in cs), cs)
            stage = 8
            send({"type": "dialog_result", "seq": j["seq"],
                  "value": {"index": None, "filter": ""}})
        else:
            send({"type": "dialog_result", "seq": j["seq"], "value": None})
    elif j.get("type") == "dispatch_result":
        done = True

check("dispatch completed (esc back)", done)
check("all stages walked", stage == 8, stage)
p.kill()
print("FAILURES:", failures if failures else "none")
raise SystemExit(1 if failures else 0)
