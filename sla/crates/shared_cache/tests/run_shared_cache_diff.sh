#!/usr/bin/env bash
# Differential run: OCaml original (lib/shared_cache.ml) vs SLA
# P2 face107 volume convergence: shared scc_push_*/
# h_push_* helpers at 22 push sites; dump-sa 35080
# -> 33455 lines (1230130 -> 1170914 B,
# -4.6%/-4.8%), fn-size over5000 0 -> 0 peak part_e
# 3573. Oracle 36 lines sha e610388f double-run
# identical (ORACLE_ONLY); JS node --jitless 36/36
# 0 diff byte-identical to before. Runner paths
# modernized + ORACLE_ONLY; native pending bear SA
# rerun (WIP, not PASS).
# port. The oracle build extracts the SHA-256 section of
# lib/provider_bedrock.ml mechanically into a Provider_bedrock
# stub (shared_cache.fingerprint's only dependency there).
set -euo pipefail
cd "$(dirname "$0")/../../../.."
OCAMLC="${OCAMLC:-$HOME/workspace/toolchain/root/usr/bin/ocamlc.opt}"
export OCAMLLIB="${OCAMLLIB:-$HOME/workspace/toolchain/root/usr/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
SLA_TEST_SLA="${SLA_TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
OCAMLRUN="${OCAMLRUN:-$HOME/workspace/toolchain/root/usr/bin/ocamlrun}"
EVIDENCE="${EVIDENCE:-/tmp/ococ-sla-evidence}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

python3 - lib/provider_bedrock.ml "$WORK/provider_bedrock.ml" <<'PY'
import sys
src = open(sys.argv[1]).read()
start = src.index("let sha256_raw")
end = src.index("let sha256_hex")
end = src.index("\n", end) + 1
open(sys.argv[2], "w").write(src[start:end])
PY
cp lib/shared_cache.ml sla/crates/shared_cache/tests/shared_cache_oracle.ml "$WORK/"
"$OCAMLC" -thread -I "$WORK" -o "$WORK/oracle" unix.cma threads.cma \
  "$WORK/provider_bedrock.ml" "$WORK/shared_cache.ml" "$WORK/shared_cache_oracle.ml"
"$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/shared_cache_ocaml.txt" 2> "$EVIDENCE/shared_cache_exn_evidence.txt"

if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY done"; exit 0; fi
"$SLA_TEST_SLA" --run-file sla/crates/shared_cache/tests/shared_cache_harness.sla > "$EVIDENCE/shared_cache_sla_raw.txt" 2> "$EVIDENCE/shared_cache_sla_stderr.txt"
python3 - "$EVIDENCE/shared_cache_sla_raw.txt" "$EVIDENCE/shared_cache_sla.txt" <<'PY'
import sys
raw = open(sys.argv[1], "rb").read().decode("utf-8", "surrogateescape")
marker = "stdout: "
pos = raw.find(marker)
if pos < 0:
    sys.exit("no stdout marker in runner output")
body = raw[pos + len(marker):]
if body.endswith("\n"):
    body = body[:-1]
out = []
i = 0
while i < len(body):
    c = body[i]
    if c == "\\" and i + 1 < len(body):
        n = body[i + 1]
        if n == "n":
            out.append("\n"); i += 2; continue
        if n == "t":
            out.append("\t"); i += 2; continue
        if n == "\\":
            out.append("\\"); i += 2; continue
        if n == '"':
            out.append('"'); i += 2; continue
        if n == "r":
            out.append("\r"); i += 2; continue
    out.append(c); i += 1
open(sys.argv[2], "w", encoding="utf-8", newline="").write("".join(out))
PY

if diff -u "$EVIDENCE/shared_cache_ocaml.txt" "$EVIDENCE/shared_cache_sla.txt" > "$EVIDENCE/shared_cache_diff.txt"; then
  echo "shared_cache differential: PASS ($(wc -l < "$EVIDENCE/shared_cache_ocaml.txt") canonical lines, 0 diff)"
else
  echo "shared_cache differential: FAIL"
  cat "$EVIDENCE/shared_cache_diff.txt"
  exit 1
fi
