#!/usr/bin/env python3
"""Static alignment check for the models anthropic env catalog face
(AB7-S395, d7e82331). No build, no oracle run: memory gate.

Verifies, from source only:
  1. cli.sla cl_models_anthropic_catalog hardcodes exactly the 16
     anthropic model ids in the bundled catalog snapshot
     (lib/catalog_snapshot.ml), set-equal, sorted, unique.
  2. cl_models_run reads ANTHROPIC_API_KEY and treats empty as unset.
  3. Formal case ab7-models-anthropic-env exists on both sides:
     SLA harness (cli_harness_seg295.sla) and oracle
     (oracle_cases.ml setup + body).
Usage: models_anthropic_alignment.py [repo_root]"""
import base64, gzip, json, re, sys
from pathlib import Path

root = Path(sys.argv[1] if len(sys.argv) > 1 else "~/workspace/ococ-s144").expanduser()
cli = (root / "sla/crates/cli/src/cli.sla").read_text()
harness = (root / "sla/crates/cli/tests/cli_harness_seg295.sla").read_text()
oracle = (root / "sla/crates/cli/tests/oracle_cases.ml").read_text()
snap_src = (root / "lib/catalog_snapshot.ml").read_text()

impl = re.findall(
    r'cl_models_push\(lines, cl_s\("anthropic"\), cl_s\("([^"]+)"\)\)', cli)

parts = re.findall(r'"([A-Za-z0-9+/=]{40,})"', snap_src)
catalog = json.loads(gzip.decompress(base64.b64decode("".join(parts))))
snap = catalog["anthropic"]["models"]

print(f"impl rows: {len(impl)}  snapshot anthropic models: {len(snap)}")
for i, m in enumerate(impl, 1):
    v = snap.get(m, {})
    print(f"{i:2} anthropic/{m:32} snapshot type={v.get('type', 'chat')} "
          f"enabled={v.get('enabled', True)} status={v.get('status')}")

assert len(impl) == 16, impl
assert impl == sorted(impl) and len(set(impl)) == 16
assert set(impl) == set(snap), (set(impl) ^ set(snap))
assert all(v.get("type", "chat") == "chat" and v.get("enabled", True)
           for v in snap.values())

run = cli.split("fn cl_models_run", 1)[1].split("\nfn cl_cmd_models", 1)[0]
assert 'cl_env_get(st, cl_s("ANTHROPIC_API_KEY"))' in run
assert "cl_len(key) > 0" in run  # empty value counts as unset
assert "cl_models_anthropic_catalog(&lines)" in run

assert harness.count('"ab7-models-anthropic-env"') == 1
assert 'cl_env_set(&st, cl_s("ANTHROPIC_API_KEY"), cl_s("sk-ant-test"))' in harness
assert oracle.count('"ab7-models-anthropic-env"') == 2  # setup + body
assert '("ANTHROPIC_API_KEY", "sk-ant-test")' in oracle

print("ALIGNMENT OK: 16/16 set-equal, env gate + formal case both sides")
