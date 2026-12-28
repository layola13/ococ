#!/usr/bin/env python3
"""Static alignment checklist for the models deepseek env face
(next unchecked provider per models-env-gap-inventory.md suggested
order: deepseek first, smallest face). No build, no oracle run:
memory gate (MemAvailable < 4GB). Muse relay 104540/104589.

Verifies, from source only:
  1. provider_env.ml known_env_names maps deepseek -> [DEEPSEEK_API_KEY]
     and the bundled snapshot env field agrees (single name, no alias).
  2. cli.sla cl_models_run has NO deepseek env gate and no hardcoded
     deepseek/* catalog rows: SLA side currently adds 0 rows when
     DEEPSEEK_API_KEY is set (the gap this face would close).
  3. Bundled snapshot deepseek has 4 models, all chat, all
     decode-eligible (aisdk+opencodeai sdk names present), all
     text-in/text-out; 2 are status=deprecated
     (deepseek-v4-flash, deepseek-v4-flash-vision-exp).
  4. Applying the traced oracle filter chain (decode -> prepare drops
     deprecated -> available_models enabled chat, no speed variant;
     see models_filter_chain_resolution.py) to the bundled snapshot
     predicts oracle-on-bundled = 2 rows:
     deepseek/deepseek-flash, deepseek/deepseek-v4-pro.
     This is a PREDICTION for the red probe, not a verified list:
     cache/file catalog precedence (file > pending > cache > bundled)
     can change the oracle rows, as the anthropic 14v16 case showed.
     Do not hardcode from this alone; differential decides.
  5. No formal case yet: neither cli_harness_seg295.sla nor
     oracle_cases.ml mentions deepseek/DEEPSEEK.
Usage: models_deepseek_alignment.py [repo_root]"""
import base64, gzip, json, re, sys
from pathlib import Path

root = Path(sys.argv[1] if len(sys.argv) > 1 else "~/workspace/ococ-s144").expanduser()
cli = (root / "sla/crates/cli/src/cli.sla").read_text()
harness = (root / "sla/crates/cli/tests/cli_harness_seg295.sla").read_text()
oracle = (root / "sla/crates/cli/tests/oracle_cases.ml").read_text()
penv = (root / "lib/provider_env.ml").read_text()
snap_src = (root / "lib/catalog_snapshot.ml").read_text()

assert '| "deepseek" -> Some [ "DEEPSEEK_API_KEY" ]' in penv

parts = re.findall(r'"([A-Za-z0-9+/=]{40,})"', snap_src)
catalog = json.loads(gzip.decompress(base64.b64decode("".join(parts))))
prov = catalog["deepseek"]
snap = prov["models"]
assert prov["env"] == ["DEEPSEEK_API_KEY"], prov["env"]

def decode_eligible(v):
    for entry in (v.get("api") or {}).values():
        sdk = entry.get("sdk") or {}
        if sdk.get("opencodeai") or sdk.get("aisdk"):
            return True
    return False

def supports_text(v):
    mod = v.get("modalities", {})
    def has_text(items):
        return not items or any(i.startswith("text") for i in items)
    return has_text(mod.get("input", [])) and has_text(mod.get("output", []))

assert len(snap) == 4, sorted(snap)
for k, v in snap.items():
    assert v.get("type", "chat") == "chat", k
    assert decode_eligible(v), k
    assert supports_text(v), k
    assert not (v.get("experimental") or {}).get("speed"), k

deprecated = sorted(k for k, v in snap.items() if v.get("status") == "deprecated")
assert deprecated == ["deepseek-v4-flash", "deepseek-v4-flash-vision-exp"], deprecated

predicted = sorted(
    k for k, v in snap.items()
    if decode_eligible(v)
    and v.get("status") != "deprecated"
    and v.get("type", "chat") == "chat"
    and supports_text(v)
    and v.get("enabled", True)
    and not (v.get("experimental") or {}).get("speed"))
assert predicted == ["deepseek-flash", "deepseek-v4-pro"], predicted

impl = re.findall(
    r'cl_models_push\(lines, cl_s\("deepseek"\), cl_s\("([^"]+)"\)\)', cli)
run = cli.split("fn cl_models_run", 1)[1].split("\nfn cl_cmd_models", 1)[0]
assert impl == [], impl
assert "DEEPSEEK_API_KEY" not in run
assert 'cl_env_get(st, cl_s("ANTHROPIC_API_KEY"))' in run
assert 'cl_env_get(st, cl_s("OPENAI_API_KEY"))' in run

assert "deepseek" not in harness.lower()
assert "deepseek" not in oracle.lower()

print(f"snapshot deepseek models: {len(snap)}  deprecated: {deprecated}")
print(f"predicted oracle-on-bundled rows: {len(predicted)}")
for m in predicted:
    print(f"  deepseek/{m}")
print("impl rows: 0  env gate in cl_models_run: none  formal case: none")
print("ALIGNMENT OK (static): deepseek gap confirmed on source; "
      "bundled prediction 2 rows vs impl 0, red probe after memory "
      "gate decides (cache/file catalog can shift oracle rows)")
