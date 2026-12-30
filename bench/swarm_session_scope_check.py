# Regression (user 2026-12-26): swarm workers are bound to
# their coordinator session. A new conversation's /swarm panel
# must not show the previous conversation's workers as
# residue; other-session and legacy unbound workers appear
# only in the explicit global view, labelled.
# Build plugins/swarm first (tui), then run this; all checks
# must print PASS. Mock host only (dialog protocol), no network.
import json, os, pathlib, subprocess, tempfile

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
state = {
    "config": {"maxWorkers": 12, "threads": 0},
    "workers": [
        {"name": "games-snake", "role": "worker", "state": "done",
         "coordinatorSessionID": "ses_old", "task": "old"},
        {"name": "mine", "role": "worker", "state": "running",
         "coordinatorSessionID": "ses_new", "task": "new"},
        {"name": "legacy", "role": "worker", "state": "done",
         "task": "legacy"},
    ],
    "retiredNames": [], "board": [], "schedules": [],
    "nextSeq": 1, "nextWorker": 4, "nextSchedule": 1,
}
sp = os.path.join(tmp, "swarm.json")
pathlib.Path(sp).write_text(json.dumps(state))
env = dict(os.environ, OPENCODE_SWARM_STATE=sp)


def panel(ses, choose_global=False):
    p = subprocess.Popen([TUI], stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, text=True, env=env)
    p.stdout.readline()  # ready
    p.stdin.write(json.dumps(
        {"type": "dispatch", "id": "swarm", "sessionID": ses}) + "\n")
    p.stdin.flush()
    dialogs = []
    for _ in range(30):
        line = p.stdout.readline()
        if not line:
            break
        j = json.loads(line)
        if j.get("type") == "dialog_clear":
            p.stdin.write(json.dumps(
                {"type": "dialog_result", "seq": j.get("seq"),
                 "value": None}) + "\n")
            p.stdin.flush()
        elif j.get("type") == "dialog" and j.get("kind") == "select":
            dialogs.append(j)
            titles = [o.get("title") for o in j.get("options", [])]
            if choose_global and any(
                    "all sessions" in (t or "") for t in titles):
                val = [i for i, t in enumerate(titles)
                       if "all sessions" in t][0]
                choose_global = False
            else:
                val = None
            p.stdin.write(json.dumps(
                {"type": "dialog_result", "seq": j.get("seq"),
                 "value": val}) + "\n")
            p.stdin.flush()
        elif j.get("type") == "dispatch_result":
            break
    p.kill()
    return dialogs


def titles(d):
    return [o["title"] for o in d["options"]]


d = panel("ses_new", choose_global=True)
check("own session worker visible",
      any("mine" in t for t in titles(d[0])), titles(d[0]))
check("other/legacy hidden by default",
      not any(t.startswith(("games-snake", "legacy"))
              for t in titles(d[0])), titles(d[0]))
check("hidden count explicit", "2 other" in str(d[0]))
check("global view shows all",
      any("games-snake" in t for t in titles(d[1]))
      and any("legacy" in t for t in titles(d[1])), titles(d[1]))

d2 = panel("ses_brand_new")
check("new conversation sees no residue",
      not any(t.startswith(("mine", "games-snake", "legacy"))
              for t in titles(d2[0])), titles(d2[0]))
check("new conversation hidden count", "3 other" in str(d2[0]))

# session preview binding (user 2026-12-30): preview only in the
# coordinator session that started the swarm; a new
# conversation/home must not show another session's preview.
def slot_preview(ses):
    p = subprocess.Popen([TUI], stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, text=True, env=env)
    p.stdout.readline()  # ready
    p.stdin.write(json.dumps(
        {"type": "slot_render",
         "input": {"sessionID": ses, "name": "", "width": 120,
                   "presentation": "panel", "focused": False}}) + "\n")
    p.stdin.flush()
    texts = []
    for _ in range(10):
        line = p.stdout.readline()
        if not line:
            break
        j = json.loads(line)
        if j.get("type") == "slot_render_result":
            texts = [t for t in j.get("slotTexts", [])
                     if t.get("path") == "session.preview"]
            break
    p.kill()
    return texts


check("session preview in coordinator session",
      any("mine" in t.get("text", "") for t in slot_preview("ses_new")))
check("no session preview in new conversation",
      slot_preview("ses_brand_new") == [])
check("no session preview without session",
      slot_preview("") == [])

print("FAILURES:", failures if failures else "none")
raise SystemExit(1 if failures else 0)
