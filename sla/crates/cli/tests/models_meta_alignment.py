#!/usr/bin/env python3
"""Static alignment checklist for the models meta env face
(next unchecked provider per models-env-gap-inventory.md suggested
order: deepseek -> xai -> meta; xai checkpoint f4f56d1a booked in
Muse relay 104603, clean-rewrite release 104616/104635, landing
urged 104671). No build, no oracle run: memory gate
(MemAvailable < 4GB).

Verifies, from source only:
  1. Env-name split (the meta-specific wrinkle): provider_env.ml
     known_env_names maps meta -> [META_API_KEY] and provider_meta.ml
     env_var agrees, but the bundled snapshot env field is
     [META_MODEL_API_KEY] and lib/cli.ml auth login also uses
     META_MODEL_API_KEY. provider_env.credential_env_names overrides
     the catalog list with known_env_names, so META_API_KEY is the
     effective credential name on that path; which name gates the
     models listing is exactly what the red probe must decide
     (probe META_API_KEY primary, META_MODEL_API_KEY as control).
  2. cli.sla cl_models_run has NO meta env gate (neither name) and
     no hardcoded meta/* catalog rows: SLA side currently adds
     0 rows when either env is set (the gap this face would close).
  3. Bundled snapshot meta has 9 models, all decode-eligible
     (aisdk+opencodeai sdk names present), none deprecated, none
     with a speed variant; 8 are type=chat, 1 is type=image
     (muse-image-1.0); muse-wonder-1.0 carries status=beta.
  4. Applying the traced oracle filter chain (decode -> prepare
     drops deprecated -> available_models enabled chat, no speed
     variant; see models_filter_chain_resolution.py) to the bundled
     snapshot predicts oracle-on-bundled = 8 rows (beta is not
     deprecated, so muse-wonder-1.0 stays in the prediction).
     This is a PREDICTION for the red probe, not a verified list:
     cache/file catalog precedence (file > pending > cache >
     bundled) can change the oracle rows, as the anthropic 14v16
     case showed. Do not hardcode from this alone; differential
     decides.
  5. No formal case yet: cli_harness_seg295.sla has no meta/META;
     oracle_cases.ml mentions meta only inside the unrelated case
     name ab7-upgrade-buildmeta.
Usage: models_meta_alignment.py [repo_root]"""
import base64, gzip, json, re, sys
from pathlib import Path

root = Path(sys.argv[1] if len(sys.argv) > 1 else "~/workspace/ococ-s144").expanduser()
cli = (root / "sla/crates/cli/src/cli.sla").read_text()
harness = (root / "sla/crates/cli/tests/cli_harness_seg295.sla").read_text()
oracle = (root / "sla/crates/cli/tests/oracle_cases.ml").read_text()
penv = (root / "lib/provider_env.ml").read_text()
pmeta = (root / "lib/provider_meta.ml").read_text()
ocaml_cli = (root / "lib/cli.ml").read_text()
snap_src = (root / "lib/catalog_snapshot.ml").read_text()

assert '| "meta" -> Some [ "META_API_KEY" ]' in penv
assert 'let env_var = "META_API_KEY"' in pmeta
assert "credential_env_names" in penv  # known names override catalog list
assert '"META_MODEL_API_KEY"' in ocaml_cli  # auth login surface

parts = re.findall(r'"([A-Za-z0-9+/=]{40,})"', snap_src)
catalog = json.loads(gzip.decompress(base64.b64decode("".join(parts))))
prov = catalog["meta"]
snap = prov["models"]
assert prov["env"] == ["META_MODEL_API_KEY"], prov["env"]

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

assert len(snap) == 9, sorted(snap)
for k, v in snap.items():
    assert decode_eligible(v), k
    assert not (v.get("experimental") or {}).get("speed"), k

deprecated = sorted(k for k, v in snap.items() if v.get("status") == "deprecated")
assert deprecated == [], deprecated
beta = sorted(k for k, v in snap.items() if v.get("status") == "beta")
assert beta == ["muse-wonder-1.0"], beta

non_chat = sorted(k for k, v in snap.items() if v.get("type", "chat") != "chat")
assert non_chat == ["muse-image-1.0"], non_chat

predicted = sorted(
    k for k, v in snap.items()
    if decode_eligible(v)
    and v.get("status") != "deprecated"
    and v.get("type", "chat") == "chat"
    and supports_text(v)
    and v.get("enabled", True)
    and not (v.get("experimental") or {}).get("speed"))
assert predicted == [
    "muse-ember-1.0", "muse-ember-1.1",
    "muse-spark-1.1", "muse-spark-1.2", "muse-spark-1.2-contributor",
    "muse-spark-1.3", "muse-spark-1.3-contributor",
    "muse-wonder-1.0"], predicted

impl = re.findall(
    r'cl_models_push\(lines, cl_s\("meta"\), cl_s\("([^"]+)"\)\)', cli)
run = cli.split("fn cl_models_run", 1)[1].split("\nfn cl_cmd_models", 1)[0]
assert impl == [], impl
assert "META_API_KEY" not in run
assert "META_MODEL_API_KEY" not in run
assert 'cl_env_get(st, cl_s("ANTHROPIC_API_KEY"))' in run
assert 'cl_env_get(st, cl_s("OPENAI_API_KEY"))' in run

assert "meta" not in harness.lower()
assert oracle.lower().count("meta") == oracle.lower().count("buildmeta") == 2

print(f"snapshot meta models: {len(snap)}  non-chat: {len(non_chat)}  "
      f"deprecated: {deprecated}  beta: {beta}")
print("env names: known/provider_meta=META_API_KEY  "
      "snapshot/auth=META_MODEL_API_KEY (split; probe both)")
print(f"predicted oracle-on-bundled rows: {len(predicted)}")
for m in predicted:
    print(f"  meta/{m}")
print("impl rows: 0  env gate in cl_models_run: none  formal case: none")
print("ALIGNMENT OK (static): meta gap confirmed on source; "
      "bundled prediction 8 rows vs impl 0, red probe after memory "
      "gate decides env name and rows (cache/file catalog can shift "
      "oracle rows)")
