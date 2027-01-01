ococ 0.1.252 (linux-x64, GitHub Actions built)

Serve parity batch, fourteen sections (q56-q69b + q65):

- model.list: realtime is a top-level field again, excess
  stripped; model/provider compatibility emits all schema
  leaves in schema order (13 model / 10 provider leaves).
- experimental.automation: Info responses are shaped to
  the schema (variant trigger/action/target, excess and
  mistyped optionals stripped); a prompt action without
  `to` defaults to the creating session, and create/list
  resolve the creating session first (unknown session
  404, workspace session rejected, directory/project
  taken from the owner; prompt targets must exist in the
  same project, subagent/shell/code need a session).
- experimental.push: expiry semantics (past bell/pause
  rejected, expired device/bell/settings pruned on read,
  expired device treated as not found / re-registered
  fresh); stored kv rows are decode-shaped (malformed
  rows absent, excess stripped at every level); bells
  cannot target subagent sessions; the sender prunes
  expired pause/bell/device before deciding targets.
- experimental.secret: set rejects an unknown projectID
  instead of silently inventing a project row; list
  filters project lists to null-project globals plus
  that project's rows and orders by name, scope, then
  creation time.
- experimental.flag.get returns the v2.6.6 five-key UI
  flag list in order, always present.
- experimental.job.list and experimental.artifacts
  (list/create/update) reject an unknown sessionID with
  404 SessionNotFoundError instead of an empty list or
  a created record.
