#!/usr/bin/env python3
"""Static inventory: models env-catalog faces in cli.sla vs provider_env.ml
known_env_names and the bundled catalog snapshot. No build, no oracle run.
Counts from the snapshot are upper bounds only: oracle `models` output also
passes Free_models.available_catalog + Models_catalog.available_models
(enabled chat, speed/prefer-free filtering), so exact rows per provider
must come from a red probe against the oracle, never from this script.
Usage: models_env_gap_inventory.py [repo_root]"""
import base64, gzip, json, re, sys
from pathlib import Path

root = Path(sys.argv[1] if len(sys.argv) > 1 else "~/workspace/ococ-s144").expanduser()
cli = (root / "sla/crates/cli/src/cli.sla").read_text()
penv = (root / "lib/provider_env.ml").read_text()
snap_src = (root / "lib/catalog_snapshot.ml").read_text()

# known_env_names: | "provider" -> Some [ "ENV"; ... ]  (may span lines)
known = {}
body = penv.split("let known_env_names", 1)[1].split("\nlet env_names", 1)[0]
for m in re.finditer(r'\|\s*"([^"]+)"\s*->\s*Some\s*\[(.*?)\]', body, re.S):
    known[m.group(1)] = re.findall(r'"([A-Z0-9_]+)"', m.group(2))

# env keys cli.sla models path actually reads
run = cli.split("fn cl_models_run", 1)[1].split("\nfn cl_cmd_models", 1)[0]
cli_env = re.findall(r'cl_env_get\(st, cl_s\("([A-Z0-9_]+)"\)\)', run)
# hardcoded catalog rows per provider in cli.sla
rows = {}
for prov, _model in re.findall(r'cl_models_push\(lines, cl_s\("([^"]+)"\), cl_s\("([^"]+)"\)\)', cli):
    rows[prov] = rows.get(prov, 0) + 1

parts = re.findall(r'"([A-Za-z0-9+/=]{40,})"', snap_src)
catalog = json.loads(gzip.decompress(base64.b64decode("".join(parts))))

print(f"known_env providers: {len(known)}  catalog providers: {len(catalog)}")
print(f"cli.sla cl_models_run env keys: {cli_env}")
print(f"cli.sla hardcoded catalog rows: {rows}")
print()
print(f"{'provider':26} {'env names (known_env_names)':58} {'snap':>5} {'chat':>5}  status")
for prov, envs in known.items():
    entry = catalog.get(prov)
    if entry is None:
        snap = chat = "-"
    else:
        models = entry.get("models", {})
        snap = str(len(models))
        chat = str(sum(1 for v in models.values()
                       if v.get("type", "chat") == "chat" and v.get("enabled", True)))
    done = [e for e in envs if e in cli_env]
    status = f"implemented ({','.join(done)}, {rows.get(prov,0)} rows)" if done else "UNCHECKED"
    print(f"{prov:26} {','.join(envs):58} {snap:>5} {chat:>5}  {status}")

unchecked = [p for p, e in known.items() if not any(x in cli_env for x in e)]
absent = [p for p in unchecked if p not in catalog]
print()
print(f"unchecked providers: {len(unchecked)}: {', '.join(unchecked)}")
print(f"unchecked and absent from snapshot: {', '.join(absent) or 'none'}")
# self-checks: the two landed faces must stay exact
assert cli_env == ["ANTHROPIC_API_KEY", "OPENAI_API_KEY"], cli_env
assert rows.get("anthropic") == 16 and rows.get("openai") == 28, rows
assert len(known) == 24 and len(unchecked) == 22
print("SELF-CHECK OK")
