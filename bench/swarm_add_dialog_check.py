# Regression (user 2026-12-26): swarm panel Add worker form
# stuck on Working. pool.add runs in the tui process under
# dialog_loading; its board.subscribe / session.spawn reverse
# RPCs raced dialog_await on stdin (each discarding the
# other's reply) and the host never serviced reverse lines
# while a dialog was open. Mock host here services reverse
# RPCs immediately, including while the Working alert is
# presented (answered only on dialog_clear, like the real
# TUI), and drives the whole Add form. All checks PASS.
# Build plugins/swarm first (tui). No network.
import json, os, pathlib, select, subprocess, tempfile, time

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
repo = os.path.join(tmp, "repo")
os.makedirs(repo)
subprocess.run(["git", "init", "-q", "-b", "main", repo], check=True)
subprocess.run(["git", "-C", repo, "-c", "user.email=a@b.c",
                "-c", "user.name=a", "commit", "-q", "--allow-empty",
                "-m", "init"], check=True)
state_path = os.path.join(tmp, "swarm.json")
env = dict(os.environ, OPENCODE_SWARM_STATE=state_path)
p = subprocess.Popen([TUI], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                     text=True, env=env, cwd=repo)
reverse_seen = []
dialogs = []
toasts = []
working_since = None
add_done_at = None
deadline = time.time() + 30


def send(obj):
    p.stdin.write(json.dumps(obj) + "\n")
    p.stdin.flush()


ready = json.loads(p.stdout.readline())
check("ready", ready.get("type") == "ready", ready)
send({"type": "dispatch", "id": "swarm", "sessionID": "ses_test"})

stage = "panel"
while time.time() < deadline:
    r, _, _ = select.select([p.stdout], [], [], 1.0)
    if not r:
        continue
    line = p.stdout.readline()
    if not line:
        break
    j = json.loads(line)
    if "reverse_id" in j and "method" in j:
        reverse_seen.append(j["method"])
        if j["method"] == "board.subscribe":
            # real host: tui part has no host caller identity
            send({"reverse_id": j["reverse_id"],
                  "error": "board.subscribe requires a plugin host "
                           "caller; there is no host to deliver "
                           "board.message events to"})
        elif j["method"] == "session.spawn":
            send({"reverse_id": j["reverse_id"],
                  "result": {"sessionID": "ses_worker1"}})
        else:
            send({"reverse_id": j["reverse_id"], "result": {}})
    elif j.get("type") == "dialog_clear":
        send({"type": "dialog_result", "seq": j.get("seq"),
              "value": None})
    elif j.get("type") == "toast":
        toasts.append(j.get("message", ""))
    elif j.get("type") == "dialog":
        dialogs.append(j)
        kind, title = j.get("kind"), j.get("title", "")
        if kind == "alert" and "Working" in (j.get("message") or ""):
            working_since = time.time()
            continue  # presented; only dialog_clear resolves it
        if kind == "alert":
            continue  # loading skeleton; dialog_clear resolves
        if kind == "select" and title.startswith("swarm —"):
            titles = [o.get("title", "") for o in j.get("options", [])]
            if stage == "panel":
                stage = "form"
                val = [i for i, t in enumerate(titles)
                       if t.startswith("Add worker")][0]
            else:
                check("worker listed after add",
                      any(t.startswith("addcheck") for t in titles),
                      titles)
                val = None
            send({"type": "dialog_result", "seq": j["seq"], "value": val})
        elif kind == "prompt" and "name" in title:
            send({"type": "dialog_result", "seq": j["seq"],
                  "value": "addcheck"})
        elif kind == "select" and "role" in title:
            send({"type": "dialog_result", "seq": j["seq"], "value": 0})
        elif kind == "select" and "model" in title:
            send({"type": "dialog_result", "seq": j["seq"], "value": 0})
        elif kind == "prompt" and "task" in title:
            send({"type": "dialog_result", "seq": j["seq"],
                  "value": "do the thing"})
        else:
            send({"type": "dialog_result", "seq": j["seq"],
                  "value": None})
    elif j.get("type") == "dispatch_result":
        add_done_at = time.time()
        break

check("dispatch completed (no Working hang)", add_done_at is not None)
check("board.subscribe reverse serviced",
      "board.subscribe" in reverse_seen, reverse_seen)
check("session.spawn reverse serviced",
      "session.spawn" in reverse_seen, reverse_seen)
check("added toast", any("addcheck" in t for t in toasts), toasts)
state = json.loads(pathlib.Path(state_path).read_text())
workers = [w for w in state.get("workers", [])
           if w.get("name") == "addcheck"]
check("worker persisted", len(workers) == 1, state.get("workers"))
if workers:
    check("worker running via host session",
          workers[0].get("state") == "running"
          and workers[0].get("sessionID") == "ses_worker1",
          workers[0])
p.kill()
print("FAILURES", failures)
raise SystemExit(1 if failures else 0)
