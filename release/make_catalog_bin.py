#!/usr/bin/env python3
"""Build catalog/catalog.bin from the embedded catalog modules.

lite-split-16M: the bundled models.dev catalog (gzip snapshot +
decoded Marshal payload) ships as an external file beside the
binary instead of String.concat embeds in lib/catalog_snapshot.ml
and lib/catalog_marshal.ml. The embeds cost ~2.2MiB idle RSS
(concat heap strings + data pages) even though catalog decode is
lazy; external file is only read when the catalog is first needed.

Regenerate from a tree that still has the embeds (main):
  python3 release/make_catalog_bin.py \
      --snapshot-ml <main>/lib/catalog_snapshot.ml \
      --marshal-ml  <main>/lib/catalog_marshal.ml \
      --out catalog/catalog.bin
"""
import argparse, base64, hashlib, re, sys

def chunks(path):
    text = open(path).read()
    return "".join(re.findall(r'"([A-Za-z0-9+/=]{40,})"', text))

def const(path, name):
    m = re.search(rf'let {name} = (?:"([^"]*)"|(\d+))', open(path).read())
    if not m: sys.exit(f"{name} not found in {path}")
    return m.group(1) if m.group(1) is not None else m.group(2)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--snapshot-ml", default="lib/catalog_snapshot.ml")
    ap.add_argument("--marshal-ml", default="lib/catalog_marshal.ml")
    ap.add_argument("--out", default="catalog/catalog.bin")
    a = ap.parse_args()
    snap_b64 = chunks(a.snapshot_ml)
    payload_b64 = chunks(a.marshal_ml)
    gzip_bytes = base64.b64decode(snap_b64)
    payload = base64.b64decode(payload_b64)
    assert hashlib.md5(snap_b64.encode()).hexdigest() == const(a.marshal_ml, "snapshot_base64_md5")
    assert hashlib.md5(payload).hexdigest() == const(a.marshal_ml, "payload_md5")
    header = "\n".join([
        "OCC-CATALOG-1",
        f"schema={const(a.marshal_ml,'schema')}",
        f"snapshot_base64_md5={const(a.marshal_ml,'snapshot_base64_md5')}",
        f"payload_md5={const(a.marshal_ml,'payload_md5')}",
        f"providers={const(a.marshal_ml,'provider_count')}",
        f"models={const(a.marshal_ml,'model_count')}",
        f"date_costs={const(a.marshal_ml,'date_cost_count')}",
        f"raw_length={const(a.snapshot_ml,'raw_length')}",
        f"gzip_len={len(gzip_bytes)}",
        f"payload_len={len(payload)}",
        "", ""])  # blank line ends header
    with open(a.out, "wb") as f:
        f.write(header.encode()); f.write(gzip_bytes); f.write(payload)
    print(f"{a.out}: header {len(header)} gzip {len(gzip_bytes)} payload {len(payload)}")

if __name__ == "__main__":
    main()
