#!/usr/bin/env python3
"""Static alignment checklist for the models xai env face
(next unchecked provider per models-env-gap-inventory.md suggested
order: deepseek -> xai; deepseek checkpoint 72da9db3 booked in
Muse relay 104600). No build, no oracle run: memory gate
(MemAvailable < 4GB).

Verifies, from source only:
  1. provider_env.ml known_env_names maps xai -> [XAI_API_KEY]
     and the bundled snapshot env field agrees (single name, no alias).
  2. cli.sla cl_models_run has NO xai env gate and no hardcoded
     xai/* catalog rows: SLA side currently adds 0 rows when
     XAI_API_KEY is set (the gap this face would close).
  3. Bundled snapshot xai has 15 models, all decode-eligible
     (aisdk+opencodeai sdk names present), none deprecated, none
     with a speed variant; only 7 are type=chat (the rest are
     image/video/speech/realtime/transcription).
  4. Applying the traced oracle filter chain (decode -> prepare drops
     deprecated -> available_models enabled chat, no speed variant;
     see models_filter_chain_resolution.py) to the bundled snapshot
     predicts oracle-on-bundled = 7 rows (the grok-4* chat set).
     This is a PREDICTION for the red probe, not a verified list:
     cache/file catalog precedence (file > pending > cache > bundled)
     can change the oracle rows, as the anthropic 14v16 case showed.
     Do not hardcode from this alone; differential decides.
  5. No formal case yet: neither cli_harness_seg295.sla nor
     oracle_cases.ml mentions xai/XAI.
Usage: models_xai_alignment.py [repo_root]"""
import base64, gzip, json, re, sys
from pathlib import Path

root = Path(sys.argv[1] if len(sys.argv) > 1 else "~/workspace/ococ-s144").expanduser()
cli = (root / "sla/crates/cli/src/cli.sla").read_text()
harness = (root / "sla/crates/cli/tests/cli_harness_seg295.sla").read_text()
oracle = (root / "sla/crates/cli/tests/oracle_cases.ml").read_text()
penv = (root / "lib/provider_env.ml").read_text()
snap_src = (root / "lib/catalog_snapshot.ml").read_text()

assert '| "xai" -> Some [ "XAI_API_KEY" ]' in penv

parts = re.findall(r'"([A-Za-z0-9+/=]{40,})"', snap_src)
catalog = json.loads(gzip.decompress(base64.b64decode("".join(parts))))
prov = catalog["xai"]
snap = prov["models"]
assert prov["env"] == ["XAI_API_KEY"], prov["env"]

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

assert len(snap) == 15, sorted(snap)
for k, v in snap.items():
    assert decode_eligible(v), k
    assert not (v.get("experimental") or {}).get("speed"), k

deprecated = sorted(k for k, v in snap.items() if v.get("status") == "deprecated")
assert deprecated == [], deprecated

non_chat = sorted(k for k, v in snap.items() if v.get("type", "chat") != "chat")
assert non_chat == [
    "grok-imagine-image", "grok-imagine-image-2.0",
    "grok-imagine-video", "grok-imagine-video-1.5",
    "grok-imagine-video-1.5-lite", "grok-tts",
    "grok-voice-3.0", "grok-voice-transcribe-2.0"], non_chat

predicted = sorted(
    k for k, v in snap.items()
    if decode_eligible(v)
    and v.get("status") != "deprecated"
    and v.get("type", "chat") == "chat"
    and supports_text(v)
    and v.get("enabled", True)
    and not (v.get("experimental") or {}).get("speed"))
assert predicted == [
    "grok-4.20-0309-non-reasoning", "grok-4.20-0309-reasoning",
    "grok-4.20-multi-agent-0309", "grok-4.3", "grok-4.5",
    "grok-4.6", "grok-4.7"], predicted

impl = re.findall(
    r'cl_models_push\(lines, cl_s\("xai"\), cl_s\("([^"]+)"\)\)', cli)
run = cli.split("fn cl_models_run", 1)[1].split("\nfn cl_cmd_models", 1)[0]
assert impl == [], impl
assert "XAI_API_KEY" not in run
assert 'cl_env_get(st, cl_s("ANTHROPIC_API_KEY"))' in run
assert 'cl_env_get(st, cl_s("OPENAI_API_KEY"))' in run

assert "xai" not in harness.lower()
assert "xai" not in oracle.lower()

print(f"snapshot xai models: {len(snap)}  non-chat: {len(non_chat)}  deprecated: {deprecated}")
print(f"predicted oracle-on-bundled rows: {len(predicted)}")
for m in predicted:
    print(f"  xai/{m}")
print("impl rows: 0  env gate in cl_models_run: none  formal case: none")
print("ALIGNMENT OK (static): xai gap confirmed on source; "
      "bundled prediction 7 rows vs impl 0, red probe after memory "
      "gate decides (cache/file catalog can shift oracle rows)")
