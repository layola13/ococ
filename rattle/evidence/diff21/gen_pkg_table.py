#!/usr/bin/env python3
"""Regenerate the TABLE / KEYLESS_ALLOWLIST rows in
../src/provider_packages.rt from the frozen oracle source
cat-sla/lib/provider_packages.ml. Prints the row literals;
the surrounding module text is hand-maintained. The slice21
differential dumps every row from both sides, so a stale
table fails byte comparison."""
import pathlib
import re

src = (
    pathlib.Path(__file__).resolve().parents[2]
    / "cat-sla/lib/provider_packages.ml"
).read_text()
rows = re.findall(
    r'\("(@opencode[^"]+)", \{ provider = "([^"]+)"; api = "([^"]+)"; auth = (\w+) \}\)',
    src,
)
auth = {
    "Api_key": "ApiKey",
    "Auth_token": "AuthToken",
    "Access_token": "AccessToken",
    "Sigv4": "Sigv4",
}
for name, provider, api, a in rows:
    print(f'    (b"{name}", b"{provider}", b"{api}", AuthKind::{auth[a]}),')
m = re.search(r"let keyless_allowlist =\s*\[(.*?)\]", src, re.S)
for k in re.findall(r'"([^"]+)"', m.group(1)):
    print(f'    b"{k}",')
