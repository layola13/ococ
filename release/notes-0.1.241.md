ococ 0.1.241 (linux-x64, GitHub Actions built)

- Serve query/payload decode parity batch: 39 local sections
  stacked onto 0.1.240 (project.list section excluded, still
  parked). Bracket/duplicate scalar query keys now fail Query
  decode in schema field order instead of being ignored into
  the handler across heapDump, mcp clientToken/client,
  location layer + pv_validate sync, secret.remove/set,
  machine.file, session.diff/contextUsage/contextRaw/log/
  form.cancel/interrupt/export, worktree/permission
  projectID, plugin.gui id (two sections merged, one code
  path, both tests kept), vcs.branch.list/diff/init,
  fs.find, session.stats, shell.output, blob.list/create,
  persistentPty.read, automation.list, artifacts.list,
  event.subscribe types, job.cancel quiet, instructions
  entry key pattern, push.device params field order,
  persistentPty payload field order, artifacts/push/
  automation/machine.add payload decode, automation.update
  excess-field strip and nested trigger/action excess strip.
- bench/cxu_web_stale_check.py derives the expected version
  from lib/cli.ml instead of a hardcoded release.

Verified: all 38 new/extended serve tests plus registration,
server_handlers, server_gap, http_server, protocol,
cxu_web_security/api pass on the stacked tree;
par30/server2/server6/server_wire fail identically on the
0.1.240 base (pre-existing). hi gate: new HOME and old HOME
(copied config/data/cache) both true iceman inference
(Steps 1, Out 21), not free-limit. Real Chromium:
cxu_web_boot_check BOOT OK; cxu_web_stale_check all PASS
(fake pre-identity serve killed + respawned, plain /cxu-web
no token/password, admin auto-login, status version
0.1.241, Chromium workbench no login screen).

Lite16/lite10 bumped to 0.1.241 (version only; lite content
is the 0.1.214 sync).

Residuals: bracket/excess wording schema-derived, not
dual-serve captured; original clone text 2.5.1 vs aligned
2.6.6; browser real-device retest and focus/background
personal confirmation still pending with the user.
