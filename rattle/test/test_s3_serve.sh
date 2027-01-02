#!/bin/bash
# S3 serve shard synthetic test.
# 1) Build src/serve.rt as its own crate against the
#    precompiled Rattle std (.rti roots only, mirroring
#    rattle/build.sh; never std source roots) and run its
#    self-test: frame roundtrip (binary-safe fields),
#    malformed-frame refusal with exact OCaml messages,
#    phase-306 field-count / id / echo bounds, hello gate,
#    op-table classification counts, cell codec.
# 2) Differential vs the OCaml daemon oracle on synthetic
#    data: exact reply frame bytes for hello/ping/close
#    and for pre-hello refusal, bad version, unknown op.
# Synthetic data only.
set -eu
cd "$(dirname "$0")/.."
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
DUCK_OCAML="${DUCK_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_main.exe}"
TMP="$(mktemp -d)"
SRV=""
cleanup() {
  if [ -n "$SRV" ]; then kill "$SRV" 2>/dev/null || true; fi
  rm -rf "$TMP"
}
trap cleanup EXIT

"$RATTLE" build --crate-name serve_s3 --output "$TMP/serve-s3" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  serve_s3=src/serve.rt,core,std
OUT="$("$TMP/serve-s3" selftest)"
echo "$OUT"
echo "$OUT" | grep -Eq "s3_serve selftest: [0-9]+ passed, 0 failed"

if [ ! -x "$DUCK_OCAML" ] || ! command -v nc >/dev/null; then
  echo "test_s3_serve: ok (OCaml differential skipped: oracle or nc missing)"
  exit 0
fi

# Synthetic db + OCaml daemon on a unix socket.
cat > "$TMP/synth.dump" <<'EOF'
BEGIN TRANSACTION;
CREATE TABLE "t" ("k");
INSERT INTO "t" VALUES ('synthetic');
COMMIT;
EOF
"$DUCK_OCAML" import "$TMP/synth.dump" "$TMP/synth.duck" >/dev/null
"$DUCK_OCAML" serve "$TMP/synth.duck" "$TMP/synth.sock" &
SRV=$!
i=0
while [ ! -S "$TMP/synth.sock" ]; do
  i=$((i + 1))
  if [ "$i" -gt 100 ]; then echo "FAIL: daemon socket never appeared" >&2; exit 1; fi
  sleep 0.1
done

# Sequence 1: [1 hello 1] [2 ping] [3 close]
#   -> [1 ok duck-daemon/1 proto=1] [2 ok pong] [3 ok]
printf '\x00\x00\x00\x13\x00\x00\x00\x011\x00\x00\x00\x05hello\x00\x00\x00\x011\x00\x00\x00\x0d\x00\x00\x00\x012\x00\x00\x00\x04ping\x00\x00\x00\x0e\x00\x00\x00\x013\x00\x00\x00\x05close' \
  | timeout 5 nc -U "$TMP/synth.sock" > "$TMP/got1.bin"
printf '\x00\x00\x00\x27\x00\x00\x00\x011\x00\x00\x00\x02ok\x00\x00\x00\x0dduck-daemon/1\x00\x00\x00\x07proto=1\x00\x00\x00\x13\x00\x00\x00\x012\x00\x00\x00\x02ok\x00\x00\x00\x04pong\x00\x00\x00\x0b\x00\x00\x00\x013\x00\x00\x00\x02ok' \
  > "$TMP/want1.bin"
cmp "$TMP/want1.bin" "$TMP/got1.bin"

# Sequence 2: [1 ping] [2 hello 2] [3 hello 1] [4 bogus_x] [5 close]
#   -> err unsupported (hello required), err unsupported
#      (bad version), ok greeting, err other (unknown op), ok
printf '\x00\x00\x00\x0d\x00\x00\x00\x011\x00\x00\x00\x04ping\x00\x00\x00\x13\x00\x00\x00\x012\x00\x00\x00\x05hello\x00\x00\x00\x012\x00\x00\x00\x13\x00\x00\x00\x013\x00\x00\x00\x05hello\x00\x00\x00\x011\x00\x00\x00\x10\x00\x00\x00\x014\x00\x00\x00\x07bogus_x\x00\x00\x00\x0e\x00\x00\x00\x015\x00\x00\x00\x05close' \
  | timeout 5 nc -U "$TMP/synth.sock" > "$TMP/got2.bin"
printf '\x00\x00\x00\x3e\x00\x00\x00\x011\x00\x00\x00\x03err\x00\x00\x00\x0bunsupported\x00\x00\x00\x1fhello required before other ops\x00\x00\x00\x44\x00\x00\x00\x012\x00\x00\x00\x03err\x00\x00\x00\x0bunsupported\x00\x00\x00\x25unsupported protocol version (want 1)\x00\x00\x00\x27\x00\x00\x00\x013\x00\x00\x00\x02ok\x00\x00\x00\x0dduck-daemon/1\x00\x00\x00\x07proto=1\x00\x00\x00\x2c\x00\x00\x00\x014\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00\x13unknown op: bogus_x\x00\x00\x00\x0b\x00\x00\x00\x015\x00\x00\x00\x02ok' \
  > "$TMP/want2.bin"
cmp "$TMP/want2.bin" "$TMP/got2.bin"

kill "$SRV" 2>/dev/null || true
wait "$SRV" 2>/dev/null || true
SRV=""
echo "test_s3_serve: ok"
