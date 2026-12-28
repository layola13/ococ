#!/usr/bin/env python3
"""Static alignment check for the models openai env catalog face
(69520be7). No build, no oracle run: memory gate.

Verifies, from source only:
  1. cli.sla cl_models_openai_catalog hardcodes 28 openai model ids,
     sorted, unique, all present in the bundled catalog snapshot
     (lib/catalog_snapshot.ml).
  2. Against the oracle filter chain (Models_catalog.prepare drops
     deprecated + non-text chat; available_models keeps enabled chat)
     the snapshot yields 29 ids; the implementation is exactly that
     set minus omni-moderation-latest (limit.context=0, moderations
     API). Whether the oracle really drops it is UNVERIFIED static:
     the differential run must confirm or the impl gains the row.
  3. cl_models_run reads OPENAI_API_KEY, empty counts as unset.
  4. Formal case ab7-models-openai-env exists on both sides: SLA
     harness (cli_harness_seg295.sla) and oracle (oracle_cases.ml
     setup + body). The oracle body was missing until this
     checkpoint; setup alone never ran the case oracle-side.
Usage: models_openai_alignment.py [repo_root]"""
import base64, gzip, json, re, sys
from pathlib import Path

root = Path(sys.argv[1] if len(sys.argv) > 1 else "~/workspace/ococ-s144").expanduser()
cli = (root / "sla/crates/cli/src/cli.sla").read_text()
harness = (root / "sla/crates/cli/tests/cli_harness_seg295.sla").read_text()
oracle = (root / "sla/crates/cli/tests/oracle_cases.ml").read_text()
snap_src = (root / "lib/catalog_snapshot.ml").read_text()

impl = re.findall(
    r'cl_models_push\(lines, cl_s\("openai"\), cl_s\("([^"]+)"\)\)', cli)

parts = re.findall(r'"([A-Za-z0-9+/=]{40,})"', snap_src)
catalog = json.loads(gzip.decompress(base64.b64decode("".join(parts))))
snap = catalog["openai"]["models"]

def supports_text(v):
    mod = v.get("modalities", {})
    def has_text(items):
        return not items or any(i.startswith("text") for i in items)
    return has_text(mod.get("input", [])) and has_text(mod.get("output", []))

# prepare: status != deprecated, chat must support text.
# available_models: enabled && type == chat.
filtered = sorted(
    k for k, v in snap.items()
    if v.get("status") != "deprecated"
    and v.get("type", "chat") == "chat"
    and supports_text(v)
    and v.get("enabled", True))

print(f"impl rows: {len(impl)}  snapshot openai models: {len(snap)}  "
      f"prepare+available filter: {len(filtered)}")
for i, m in enumerate(impl, 1):
    print(f"{i:2} openai/{m}")
delta = sorted(set(filtered) - set(impl))
print(f"filter-minus-impl delta: {delta}")
for m in delta:
    v = snap[m]
    print(f"   {m}: limit={v.get('limit')} "
          f"recommended_api={v.get('api', {}) and v.get('recommended_api')}")

assert len(impl) == 28, impl
assert impl == sorted(impl) and len(set(impl)) == 28
assert set(impl) <= set(snap), set(impl) - set(snap)
assert delta == ["omni-moderation-latest"], delta
assert not (set(impl) - set(filtered)), set(impl) - set(filtered)

run = cli.split("fn cl_models_run", 1)[1].split("\nfn cl_cmd_models", 1)[0]
assert 'cl_env_get(st, cl_s("OPENAI_API_KEY"))' in run
assert "cl_len(key) > 0" in run  # empty value counts as unset
assert "cl_models_openai_catalog(&lines)" in run

assert harness.count('"ab7-models-openai-env"') == 1
assert 'cl_env_set(&st, cl_s("OPENAI_API_KEY"), cl_s("sk-test"))' in harness
assert oracle.count('"ab7-models-openai-env"') == 2  # setup + body
assert '("OPENAI_API_KEY", "sk-test")' in oracle

print("ALIGNMENT OK (static): 28 impl = 29 filtered - omni-moderation-latest "
      "(delta unverified, differential decides); env gate + formal case both sides")
