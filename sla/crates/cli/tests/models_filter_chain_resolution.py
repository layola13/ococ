#!/usr/bin/env python3
"""Static resolution of the two open models-env deltas (no build, no
oracle run: memory gate). Muse relay 104098 checkpoint.

Chain traced in source (oracle `opencode models`, no server):
  load_context: load_catalog (populate precedence file > pending >
    cache > bundled > fetch, lib/catalog_fetch.ml) -> decode_source_model
    per model (lib/models_catalog.ml: a chat model with no eligible
    route -- decode_route package_of = None for every api entry --
    decodes to None and never enters the catalog)
    -> Models_catalog.prepare (drops status=deprecated, non-text chat)
    -> apply_config -> discover -> finalize (Free_models.prepare,
       opencode-provider only)
  models command (lib/cli.ml): Free_models.available_catalog
    (provider_available: env credential) |> available_models
    (enabled && type=chat && speed_offered), sort_uniq
    + configured_models.

Findings asserted below from the bundled snapshot + cli.sla:
  1. openai omni-moderation-latest: sole api entry is "moderations"
     with sdk={} -> package_of=None -> not eligible -> dropped at
     DECODE, before prepare. The 29-row prepare+available filter in
     models_openai_alignment.py therefore over-counts by exactly this
     row; oracle-on-bundled = 28 = implementation. No missing row.
  2. anthropic claude-opus-4-5{,-20251101}: status=deprecated in the
     bundled snapshot -> dropped by prepare unconditionally.
     Oracle-on-bundled = 14 anthropic rows, implementation lists 16.
     The morning probe (59->75, 16 anthropic rows) cannot have run
     on the bundled snapshot; it must have hit a cache/file catalog
     where those rows were not deprecated (or extra rows existed).
     The formal case ab7-models-anthropic-env runs with an isolated
     home dir, so its oracle side should see bundled -> expect a
     2-row diff at differential time unless the harness seeds a
     catalog cache. Do NOT pre-fix the impl on static evidence
     alone: differential decides, then impl drops the 2 rows or
     this note records the cache seeding.
Usage: models_filter_chain_resolution.py [repo_root]"""
import base64, gzip, json, re, sys
from pathlib import Path

root = Path(sys.argv[1] if len(sys.argv) > 1 else "~/workspace/ococ-s144").expanduser()
cli = (root / "sla/crates/cli/src/cli.sla").read_text()
snap_src = (root / "lib/catalog_snapshot.ml").read_text()
mc = (root / "lib/models_catalog.ml").read_text()
cf = (root / "lib/catalog_fetch.ml").read_text()

# Source anchors for the traced chain (fail loudly if it moves).
assert "model.status <> \"deprecated\"" in mc          # prepare drop
assert "model.enabled && model.type_ = \"chat\"" in mc  # available_models
assert "file > pending > cache > bundled > fetch" in cf  # populate order

parts = re.findall(r'"([A-Za-z0-9+/=]{40,})"', snap_src)
catalog = json.loads(gzip.decompress(base64.b64decode("".join(parts))))

def decode_eligible(v):
    """chat route eligibility, simplified package_of: some api entry
    carries an opencodeai or aisdk sdk name. (loadable() may still
    reject an unknown @opencode/ai/* name, falling back to aisdk;
    every row asserted below has an aisdk name too, omni has none.)"""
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

def oracle_on_bundled(prov):
    return sorted(
        k for k, v in catalog[prov]["models"].items()
        if decode_eligible(v)                       # decode_source_model
        and v.get("status") != "deprecated"         # prepare
        and v.get("type", "chat") == "chat"
        and supports_text(v)                        # prepare
        and v.get("enabled", True)                  # available_models
        and not (v.get("experimental") or {}).get("speed"))  # speed_offered

impl_a = re.findall(r'cl_models_push\(lines, cl_s\("anthropic"\), cl_s\("([^"]+)"\)\)', cli)
impl_o = re.findall(r'cl_models_push\(lines, cl_s\("openai"\), cl_s\("([^"]+)"\)\)', cli)
ora_a, ora_o = oracle_on_bundled("anthropic"), oracle_on_bundled("openai")

omni = catalog["openai"]["models"]["omni-moderation-latest"]
assert list(omni["api"]) == ["moderations"] and omni["api"]["moderations"]["sdk"] == {}
assert not decode_eligible(omni)
print(f"openai: impl {len(impl_o)}  oracle-on-bundled {len(ora_o)}  "
      f"delta impl-oracle {sorted(set(impl_o)-set(ora_o))} "
      f"oracle-impl {sorted(set(ora_o)-set(impl_o))}")
assert impl_o == ora_o, (sorted(set(impl_o) ^ set(ora_o)))

dep = sorted(k for k, v in catalog["anthropic"]["models"].items()
             if v.get("status") == "deprecated")
print(f"anthropic: impl {len(impl_a)}  oracle-on-bundled {len(ora_a)}  "
      f"deprecated-in-snapshot {dep}")
assert dep == ["claude-opus-4-5", "claude-opus-4-5-20251101"]
assert sorted(set(impl_a) - set(ora_a)) == dep
assert not (set(ora_a) - set(impl_a))

print("RESOLUTION OK (static): omni dropped at decode (openai 28 exact); "
      "anthropic deprecated 2 dropped by prepare on bundled (14 vs impl 16, "
      "morning probe must have used cache/file catalog; differential decides)")
