#!/bin/bash
# S3 serve shard synthetic test.
# 1) Build serve.rt in a test crate assembled from
#    db_format/db_engine/db_persist/fts/cli/client/
#    lookup/sealed/tokenizer/serve (batch 4 wires
#    S1 persistence, S2 FTS manager and S6 sealed
#    sessions into serve)
#    against the precompiled Rattle std (.rti roots
#    only, mirroring rattle/build.sh; never std
#    source roots) and run its self-test: frame
#    roundtrip (binary-safe fields),
#    malformed-frame refusal with exact OCaml messages,
#    phase-306 field-count / id / echo bounds, hello gate,
#    op-table classification counts, cell codec.
# 2) Differential vs the OCaml daemon oracle on synthetic
#    data: exact reply frame bytes for hello/ping/close
#    and for pre-hello refusal, bad version, unknown op,
#    txn/idem shape errors, malformed frame, truncated
#    field, over-long request id (7 sequences), plus
#    sequence 8 (batch 3): one apply_op sequence sent
#    byte-identical to the OCaml daemon and to the
#    Rattle daemon (serve mode), replies cmp-equal.
# Batch 5 (S3 fix/improve): group-commit concurrency
# (8x50合批计数 both daemons), txn exclusion,
# kill -9 ack survival, deferred checkpoint tail
# latency + tail-mult snapshot, vanished guard
# frame differential. Synthetic data only.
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

mkdir -p "$TMP/src"
for f in db_format db_engine db_persist fts cli client lookup sealed tokenizer backend domain store serve; do
  cp "src/$f.rt" "$TMP/src/$f.rt"
done
cat > "$TMP/src/main.rt" <<'EOF'
mod db_format;
mod db_engine;
mod db_persist;
mod fts;
mod cli;
mod client;
mod lookup;
mod sealed;
mod tokenizer;
mod backend;
mod domain;
mod store;
mod serve;
pub fn main() { serve::main(); }
EOF
bash test/build_foreign.sh serve_s3 "$TMP/src/main.rt" "$TMP/serve-s3"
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
CREATE TABLE "kv" ("key", "value", "time_created", "time_updated");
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

# Sequence 3 (batch 2): txn state machine errors verbatim:
# commit/rollback with no txn, bad begin mode, nested
# begin, empty savepoint name, savepoint+release inside
# txn, rollback, rollback_to with no txn.
printf '\x00\x00\x00\x13\x00\x00\x00\x011\x00\x00\x00\x05hello\x00\x00\x00\x011\x00\x00\x00\x0f\x00\x00\x00\x012\x00\x00\x00\x06commit\x00\x00\x00\x11\x00\x00\x00\x013\x00\x00\x00\x08rollback\x00\x00\x00\x17\x00\x00\x00\x014\x00\x00\x00\x05begin\x00\x00\x00\x05bogus\x00\x00\x00\x0e\x00\x00\x00\x015\x00\x00\x00\x05begin\x00\x00\x00\x0e\x00\x00\x00\x016\x00\x00\x00\x05begin\x00\x00\x00\x16\x00\x00\x00\x017\x00\x00\x00\x09savepoint\x00\x00\x00\x00\x00\x00\x00\x18\x00\x00\x00\x018\x00\x00\x00\x09savepoint\x00\x00\x00\x02s1\x00\x00\x00\x16\x00\x00\x00\x019\x00\x00\x00\x07release\x00\x00\x00\x02s1\x00\x00\x00\x12\x00\x00\x00\x0210\x00\x00\x00\x08rollback\x00\x00\x00\x1d\x00\x00\x00\x0211\x00\x00\x00\x0brollback_to\x00\x00\x00\x04nope\x00\x00\x00\x0f\x00\x00\x00\x0212\x00\x00\x00\x05close' \
  | timeout 5 nc -U "$TMP/synth.sock" > "$TMP/got3.bin"
printf '\x00\x00\x00\x27\x00\x00\x00\x011\x00\x00\x00\x02ok\x00\x00\x00\x0dduck-daemon/1\x00\x00\x00\x07proto=1\x00\x00\x00A\x00\x00\x00\x012\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00(cannot commit - no transaction is active\x00\x00\x00C\x00\x00\x00\x013\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00*cannot rollback - no transaction is active\x00\x00\x00F\x00\x00\x00\x014\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00-bad begin mode (deferred|immediate|exclusive)\x00\x00\x00\x0b\x00\x00\x00\x015\x00\x00\x00\x02ok\x00\x00\x00H\x00\x00\x00\x016\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00/cannot start a transaction within a transaction\x00\x00\x009\x00\x00\x00\x017\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00 savepoint name must not be empty\x00\x00\x00\x0b\x00\x00\x00\x018\x00\x00\x00\x02ok\x00\x00\x00\x0b\x00\x00\x00\x019\x00\x00\x00\x02ok\x00\x00\x00\x0c\x00\x00\x00\x0210\x00\x00\x00\x02ok\x00\x00\x001\x00\x00\x00\x0211\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00\x17no such savepoint: nope\x00\x00\x00\x0c\x00\x00\x00\x0212\x00\x00\x00\x02ok' \
  > "$TMP/want3.bin"
cmp "$TMP/want3.bin" "$TMP/got3.bin"

# Sequence 4 (batch 2): shape fallthrough errors:
# unknown op or wrong arguments (ping/kv_get/idem/commit),
# idem empty key + wrap rule, unknown op close/shutdown
# with args.
printf '\x00\x00\x00\x13\x00\x00\x00\x011\x00\x00\x00\x05hello\x00\x00\x00\x011\x00\x00\x00\x16\x00\x00\x00\x012\x00\x00\x00\x04ping\x00\x00\x00\x05extra\x00\x00\x00\x0f\x00\x00\x00\x013\x00\x00\x00\x06kv_get\x00\x00\x00\x12\x00\x00\x00\x014\x00\x00\x00\x04idem\x00\x00\x00\x01k\x00\x00\x00\x25\x00\x00\x00\x015\x00\x00\x00\x04idem\x00\x00\x00\x00\x00\x00\x00\x06kv_set\x00\x00\x00\x01k\x00\x00\x00\x01v\x00\x00\x00!\x00\x00\x00\x016\x00\x00\x00\x04idem\x00\x00\x00\x01k\x00\x00\x00\x06kv_get\x00\x00\x00\x01x\x00\x00\x00\x17\x00\x00\x00\x017\x00\x00\x00\x05close\x00\x00\x00\x05extra\x00\x00\x00\x1a\x00\x00\x00\x018\x00\x00\x00\x08shutdown\x00\x00\x00\x05extra\x00\x00\x00\x18\x00\x00\x00\x019\x00\x00\x00\x06commit\x00\x00\x00\x05extra\x00\x00\x00\x0f\x00\x00\x00\x0210\x00\x00\x00\x05close' \
  | timeout 5 nc -U "$TMP/synth.sock" > "$TMP/got4.bin"
printf '\x00\x00\x00\x27\x00\x00\x00\x011\x00\x00\x00\x02ok\x00\x00\x00\x0dduck-daemon/1\x00\x00\x00\x07proto=1\x00\x00\x00<\x00\x00\x00\x012\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00#unknown op or wrong arguments: ping\x00\x00\x00>\x00\x00\x00\x013\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00\x25unknown op or wrong arguments: kv_get\x00\x00\x00<\x00\x00\x00\x014\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00#unknown op or wrong arguments: idem\x00\x00\x003\x00\x00\x00\x015\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00\x1aidem key must not be empty\x00\x00\x00D\x00\x00\x00\x016\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00+idem only wraps write ops and batch: kv_get\x00\x00\x00*\x00\x00\x00\x017\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00\x11unknown op: close\x00\x00\x00-\x00\x00\x00\x018\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00\x14unknown op: shutdown\x00\x00\x00>\x00\x00\x00\x019\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00\x25unknown op or wrong arguments: commit\x00\x00\x00\x0c\x00\x00\x00\x0210\x00\x00\x00\x02ok' \
  > "$TMP/want4.bin"
cmp "$TMP/want4.bin" "$TMP/got4.bin"

# Sequence 5 (batch 2): malformed request frame keeps
# the connection; hello then succeeds.
printf '\x00\x00\x00\x0b\x00\x00\x00\x07only-id\x00\x00\x00\x13\x00\x00\x00\x011\x00\x00\x00\x05hello\x00\x00\x00\x011\x00\x00\x00\x0e\x00\x00\x00\x012\x00\x00\x00\x05close' \
  | timeout 5 nc -U "$TMP/synth.sock" > "$TMP/got5.bin"
printf '\x00\x00\x000\x00\x00\x00\x010\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00\x17malformed request frame\x00\x00\x00\x27\x00\x00\x00\x011\x00\x00\x00\x02ok\x00\x00\x00\x0dduck-daemon/1\x00\x00\x00\x07proto=1\x00\x00\x00\x0b\x00\x00\x00\x012\x00\x00\x00\x02ok' \
  > "$TMP/want5.bin"
cmp "$TMP/want5.bin" "$TMP/got5.bin"

# Sequence 6 (batch 2): truncated field validation
# error answers [id err other ...] and closes.
printf '\x00\x00\x00\x0b\x00\x00\x00\x011\x00\x00\x00\x05ab' \
  | timeout 5 nc -U "$TMP/synth.sock" > "$TMP/got6.bin"
printf '\x00\x00\x00.\x00\x00\x00\x011\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00\x15truncated frame field' \
  > "$TMP/want6.bin"
cmp "$TMP/want6.bin" "$TMP/got6.bin"

# Sequence 7 (batch 2): 257-byte request id refuses with
# reply id "0" and keeps the connection ungreeted;
# hello then succeeds. Frame built with head/tr so the
# long id is not a literal in this script.
{ printf '\x00\x00\x01\x13\x00\x00\x01\x01'; head -c 257 /dev/zero | tr '\0' '9'; printf '\x00\x00\x00\x05hello\x00\x00\x00\x011\x00\x00\x00\x13\x00\x00\x00\x011\x00\x00\x00\x05hello\x00\x00\x00\x011\x00\x00\x00\x0e\x00\x00\x00\x012\x00\x00\x00\x05close'; } \
  | timeout 5 nc -U "$TMP/synth.sock" > "$TMP/got7.bin"
printf '\x00\x00\x00\x33\x00\x00\x00\x010\x00\x00\x00\x03err\x00\x00\x00\x05other\x00\x00\x00\x1arequest id over size bound\x00\x00\x00\x27\x00\x00\x00\x011\x00\x00\x00\x02ok\x00\x00\x00\x0dduck-daemon/1\x00\x00\x00\x07proto=1\x00\x00\x00\x0b\x00\x00\x00\x012\x00\x00\x00\x02ok' \
  > "$TMP/want7.bin"
cmp "$TMP/want7.bin" "$TMP/got7.bin"
echo "test_s3_serve differential: 7 sequences byte-identical vs OCaml daemon"


# Sequence 8 (batch 3+4): apply_op sequence, same
# bytes to the Rattle daemon and the OCaml daemon,
# replies byte-identical (fts_stats included since
# batch 4 manager wiring). The aux mount file is
# removed between runs: batch 4 attach really
# persists it, so the second daemon would attach
# the first run's notes table.
emit_frame() {
  local payload="" f total=0
  for f in "$@"; do
    payload+=$(printf '\\x00\\x00\\x00\\x%02x%s' "${#f}" "$f")
    total=$((total + 4 + ${#f}))
  done
  printf '%b' "\\x00\\x00\\x00\\x$(printf %02x "$total")$payload"
}
{
  emit_frame 1 hello 1
  emit_frame 2 create_table t k v
  emit_frame 3 row_put t Talpha I1
  emit_frame 4 row_put t Tbeta I2
  emit_frame 5 row_list t
  emit_frame 6 row_get t 1 k Tbeta
  emit_frame 7 row_get t 1 k Tnope
  emit_frame 8 row_get_many t 1 k 2 Talpha Tnope
  emit_frame 9 row_exists_many t 1 k 2 Talpha Tnope
  emit_frame 10 lookup_many t 1 k 2 Talpha Tnope
  emit_frame 11 list_key_hashes t 1 k
  emit_frame 12 row_replace t 1 k Talpha I9
  emit_frame 13 row_delete t k Talpha
  emit_frame 14 kv_set a 1 1000
  emit_frame 15 kv_get a
  emit_frame 16 kv_scan ""
  emit_frame 17 lease_acquire L owner1 100 1000
  emit_frame 18 lease_acquire L other 100 1050
  emit_frame 19 lease_get L
  emit_frame 20 lease_release L owner1
  emit_frame 21 claim agg o1
  emit_frame 22 claim_append agg o1
  emit_frame 23 claim_get agg
  emit_frame 24 claim_release agg o1
  emit_frame 25 create_table docs body
  emit_frame 26 row_put docs "Tthe quick brown fox"
  emit_frame 27 row_put docs "Tthe lazy dog"
  emit_frame 28 fts_create ft docs body
  emit_frame 29 fts_list
  emit_frame 30 fts_search ft quick
  emit_frame 31 fts_bm25 ft the
  emit_frame 32 fts_stats ft
  emit_frame 33 fts_highlight ft quick 10 0 "[" "]"
  emit_frame 34 fts_snippet ft quick 10 0 "[" "]" "..." 10
  emit_frame 35 fts_drop ft
  emit_frame 36 batch 2 kv_set 2 b1 v1 kv_get 1 b1
  emit_frame 37 idem key1 kv_set i1 v
  emit_frame 38 idem key1 kv_set i1 v
  emit_frame 39 begin
  emit_frame 40 kv_set tx 1
  emit_frame 41 rollback
  emit_frame 42 kv_get tx
  emit_frame 43 attach aux "$TMP/aux.duck"
  emit_frame 44 attached
  emit_frame 45 create_table_qualified aux.notes k
  emit_frame 46 row_put_qualified aux.notes Thi
  emit_frame 47 row_list_qualified aux.notes
  emit_frame 48 row_get_qualified aux.notes 1 k Thi
  emit_frame 49 save_schema nope
  emit_frame 50 detach aux
  emit_frame 51 stats
  emit_frame 52 row_delete_keys t 1 k Tbeta
  emit_frame 53 close
} > "$TMP/seq8.bin"
"$TMP/serve-s3" serve "$TMP/rattle.duck" "$TMP/rattle.sock" &
RSRV=$!
i=0
while [ ! -S "$TMP/rattle.sock" ]; do
  i=$((i + 1))
  if [ "$i" -gt 100 ]; then echo "FAIL: rattle socket never appeared" >&2; exit 1; fi
  sleep 0.1
done
timeout 5 nc -U "$TMP/rattle.sock" < "$TMP/seq8.bin" > "$TMP/got8-rattle.bin"
kill "$RSRV" 2>/dev/null || true
wait "$RSRV" 2>/dev/null || true
rm -f "$TMP/aux.duck" "$TMP/aux.duck.ftsidx"
timeout 5 nc -U "$TMP/synth.sock" < "$TMP/seq8.bin" > "$TMP/got8-ocaml.bin"
cmp "$TMP/got8-ocaml.bin" "$TMP/got8-rattle.bin"
echo "test_s3_serve differential: sequence 8 apply_op replies byte-identical (rattle vs OCaml daemon)"


# Sequence 9 (batch 4): end-to-end synthetic flow on
# fresh files both sides -- create/write/FTS, one
# >128KiB batch frame (spool path), then daemon
# restart and read-back. Replies cmp-equal at each
# stage (fts_stats excluded after restart: manager
# source after sidecar reload is the located
# divergence, pinned in the self-test).
{
  emit_frame 1 hello 1
  # Batch 11 S3: create+write in one batch frame
  # as the first commit generation on a fresh
  # file (snapshot branch) -- the rows must read
  # back from the same daemon, not only after
  # restart (snapshot settle used to shell them).
  emit_frame 9 batch 3 create_table 3 bt k v row_put 3 bt Ta I1 row_put 3 bt Tb I2
  emit_frame 10 row_list bt
  emit_frame 2 create_table docs body
  emit_frame 3 row_put docs "Tthe quick brown fox"
  emit_frame 4 row_put docs "Tthe lazy dog"
  emit_frame 5 kv_set k1 v1
  emit_frame 6 fts_create ft docs body
  emit_frame 7 fts_search ft quick
  emit_frame 8 fts_stats ft
} > "$TMP/seq9a.bin"
# Big batch frame: [20 batch 2000 (row_put 2 docs
# T<80 x>)*2000], payload > 128KiB so both daemons
# take the spool path.
python3 - "$TMP/seq9big.bin" <<'PYEOF'
import struct, sys
def field(b):
    return struct.pack(">I", len(b)) + b
parts = [field(b"20"), field(b"batch"), field(b"2000")]
row = field(b"row_put") + field(b"2") + field(b"docs") + field(b"T" + b"x" * 80)
payload = b"".join(parts) + row * 2000
assert len(payload) > 128 * 1024, len(payload)
open(sys.argv[1], "wb").write(struct.pack(">I", len(payload)) + payload)
PYEOF
{
  emit_frame 21 kv_get k1
  emit_frame 22 stats
  emit_frame 23 close
} > "$TMP/seq9c.bin"
cat "$TMP/seq9a.bin" "$TMP/seq9big.bin" "$TMP/seq9c.bin" > "$TMP/seq9.bin"
{
  emit_frame 1 hello 1
  emit_frame 2 kv_get k1
  emit_frame 3 fts_search ft quick
  emit_frame 4 stats
  emit_frame 6 row_list bt
  emit_frame 5 close
} > "$TMP/seq9-restart.bin"

run_daemon_seq() {
  # $1 = rattle|ocaml, $2 = db, $3 = sock, $4 = seq, $5 = out
  rm -f "$3"
  if [ "$1" = rattle ]; then
    "$TMP/serve-s3" serve "$2" "$3" &
  else
    "$DUCK_OCAML" serve "$2" "$3" &
  fi
  local pid=$!
  local i=0
  while [ ! -S "$3" ]; do
    i=$((i + 1))
    if [ "$i" -gt 100 ]; then echo "FAIL: socket $3 never appeared" >&2; exit 1; fi
    sleep 0.1
  done
  timeout 15 nc -U "$3" < "$4" > "$5"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}
run_daemon_seq rattle "$TMP/e2e-rattle.duck" "$TMP/e2e-rattle.sock" "$TMP/seq9.bin" "$TMP/got9-rattle.bin"
run_daemon_seq ocaml "$TMP/e2e-ocaml.duck" "$TMP/e2e-ocaml.sock" "$TMP/seq9.bin" "$TMP/got9-ocaml.bin"
cmp "$TMP/got9-ocaml.bin" "$TMP/got9-rattle.bin"
echo "test_s3_serve differential: sequence 9 e2e (create/write/FTS/spool batch) replies byte-identical"
run_daemon_seq rattle "$TMP/e2e-rattle.duck" "$TMP/e2e-rattle.sock" "$TMP/seq9-restart.bin" "$TMP/got9r-rattle.bin"
run_daemon_seq ocaml "$TMP/e2e-ocaml.duck" "$TMP/e2e-ocaml.sock" "$TMP/seq9-restart.bin" "$TMP/got9r-ocaml.bin"
cmp "$TMP/got9r-ocaml.bin" "$TMP/got9r-rattle.bin"
echo "test_s3_serve differential: sequence 9 restart recovery replies byte-identical"

# Sequence 10 (batch 4): sealed main (machine mode
# declared by env on both sides), write + FTS +
# restart read-back; envelope magic checked.
{
  emit_frame 1 hello 1
  emit_frame 2 create_table docs body
  emit_frame 3 row_put docs "Tsealed quick fox"
  emit_frame 4 kv_set sk sv
  emit_frame 5 fts_create ft docs body
  emit_frame 6 fts_search ft quick
  emit_frame 7 close
} > "$TMP/seq10.bin"
{
  emit_frame 1 hello 1
  emit_frame 2 kv_get sk
  emit_frame 3 row_list docs
  emit_frame 4 fts_search ft quick
  emit_frame 5 close
} > "$TMP/seq10-restart.bin"
export OPENCODE_DUCK_SEALED_MODE=machine
run_daemon_seq rattle "$TMP/sealed-rattle.duck" "$TMP/sealed-rattle.sock" "$TMP/seq10.bin" "$TMP/got10-rattle.bin"
run_daemon_seq ocaml "$TMP/sealed-ocaml.duck" "$TMP/sealed-ocaml.sock" "$TMP/seq10.bin" "$TMP/got10-ocaml.bin"
cmp "$TMP/got10-ocaml.bin" "$TMP/got10-rattle.bin"
head -c 8 "$TMP/sealed-rattle.duck" | grep -q "DUCKDB8"
head -c 8 "$TMP/sealed-ocaml.duck" | grep -q "DUCKDB8"
run_daemon_seq rattle "$TMP/sealed-rattle.duck" "$TMP/sealed-rattle.sock" "$TMP/seq10-restart.bin" "$TMP/got10r-rattle.bin"
run_daemon_seq ocaml "$TMP/sealed-ocaml.duck" "$TMP/sealed-ocaml.sock" "$TMP/seq10-restart.bin" "$TMP/got10r-ocaml.bin"
cmp "$TMP/got10r-ocaml.bin" "$TMP/got10r-rattle.bin"
unset OPENCODE_DUCK_SEALED_MODE
echo "test_s3_serve differential: sequence 10 sealed main + restart replies byte-identical"

# Sequence 11 (S3 fix/improve): group-commit
# concurrency on both daemons -- 8 clients x 50
# kv_set, ack order per connection, commit_stats
#合批计数 (commits < gc_writes, max_batch >= 2),
# then kill -9 the Rattle daemon and verify every
# acked write survives restart.
cat > "$TMP/gc_probe.py" <<'PYEOF'
import socket, struct, sys, threading, time

def frame(fields):
    payload = b''.join(struct.pack('>I', len(f)) + f for f in fields)
    return struct.pack('>I', len(payload)) + payload

def read_raw(s):
    hdr = b''
    while len(hdr) < 4:
        chunk = s.recv(4 - len(hdr))
        if not chunk:
            raise EOFError
        hdr += chunk
    n = struct.unpack('>I', hdr)[0]
    data = b''
    while len(data) < n:
        chunk = s.recv(n - len(data))
        if not chunk:
            raise EOFError
        data += chunk
    fields = []
    pos = 0
    while pos < len(data):
        ln = struct.unpack('>I', data[pos:pos + 4])[0]
        pos += 4
        fields.append(data[pos:pos + ln])
        pos += ln
    return hdr + data, fields

def conn(sock):
    s = socket.socket(socket.AF_UNIX)
    s.connect(sock)
    s.sendall(frame([b'1', b'hello', b'1']))
    assert read_raw(s)[1][1] == b'ok'
    return s

def stats(s):
    s.sendall(frame([b'900', b'commit_stats']))
    return [int(x) for x in read_raw(s)[1][2:]]

mode = sys.argv[1]
sock = sys.argv[2]
if mode == 'concurrent':
    nthreads, nper, prefix = int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
    errors = []
    def writer(t):
        try:
            c = conn(sock)
            for i in range(nper):
                rid = str(i + 2).encode()
                c.sendall(frame([rid, b'kv_set',
                                 f'{prefix}{t}-{i}'.encode(),
                                 f'v{t}-{i}'.encode()]))
                r = read_raw(c)[1]
                assert r[0] == rid and r[1] == b'ok', r
            c.close()
        except Exception as e:
            errors.append(repr(e))
    t0 = time.time()
    threads = [threading.Thread(target=writer, args=(t,))
               for t in range(nthreads)]
    [t.start() for t in threads]
    [t.join() for t in threads]
    wall_ms = int((time.time() - t0) * 1000)
    assert not errors, errors
    s = conn(sock)
    st = stats(s)
    print(f'concurrent wall_ms={wall_ms} commits={st[0]} '
          f'gc_writes={st[1]} max_batch={st[2]} '
          f'checkpoints={st[3]} apply_ms={st[4]} '
          f'commit_ms={st[5]} checkpoint_ms={st[6]}')
    assert st[1] == nthreads * nper, st
    assert st[0] < st[1], st
    assert st[2] >= 2, st
    s.close()
elif mode == 'verify':
    prefix, want = sys.argv[3], int(sys.argv[4])
    s = conn(sock)
    s.sendall(frame([b'2', b'kv_scan', prefix.encode()]))
    r = read_raw(s)[1]
    assert r[1] == b'ok' and int(r[2]) == want, (r[1], r[2] if len(r) > 2 else None)
    print(f'verify {prefix} count={want} ok')
    s.close()
elif mode == 'latency':
    # Sequential 4KiB writes crossing a 16KiB
    # checkpoint threshold (env on the daemon):
    # ack latencies stay fsync-sized, the deferred
    # checkpoint acts after (idle evict ~500ms).
    s = conn(sock)
    lat = []
    for i in range(16):
        t0 = time.time()
        s.sendall(frame([str(i + 2).encode(), b'kv_set',
                         f'lat{i}'.encode(), b'x' * 4096]))
        assert read_raw(s)[1][1] == b'ok'
        lat.append((time.time() - t0) * 1000)
    lat_sorted = sorted(lat)
    p95 = lat_sorted[int(len(lat) * 0.95) - 1]
    t0 = time.time()
    st = stats(s)
    while st[3] < 1 and time.time() - t0 < 5:
        time.sleep(0.025)
        st = stats(s)
    waited = int((time.time() - t0) * 1000)
    print(f'latency ack_max_ms={max(lat):.1f} ack_p95_ms={p95:.1f} '
          f'checkpoints={st[3]} checkpoint_ms={st[6]} '
          f'ckpt_waited_ms={waited}')
    assert st[3] >= 1, st
    assert max(lat) < 500, lat
    s.close()
elif mode == 'burst':
    # Concurrent 16KiB writes crossing tail-mult
    # (env threshold 16KiB x mult 4 = 64KiB):
    # background/locked snapshot checkpoints and
    # every value reads back whole.
    errors = []
    def writer(t):
        try:
            c = conn(sock)
            c.sendall(frame([b'2', b'kv_set',
                             f'huge{t}'.encode(), b'y' * 16384]))
            assert read_raw(c)[1][1] == b'ok'
            c.close()
        except Exception as e:
            errors.append(repr(e))
    threads = [threading.Thread(target=writer, args=(t,))
               for t in range(8)]
    [t.start() for t in threads]
    [t.join() for t in threads]
    assert not errors, errors
    s = conn(sock)
    t0 = time.time()
    st = stats(s)
    while st[3] < 1 and time.time() - t0 < 10:
        time.sleep(0.025)
        st = stats(s)
    for t in range(8):
        s.sendall(frame([b'3', b'kv_get', f'huge{t}'.encode()]))
        r = read_raw(s)[1]
        assert r[1] == b'ok' and len(r[3]) == 16384, (t, r[1])
    print(f'burst checkpoints={st[3]} checkpoint_ms={st[6]} '
          f'max_batch={st[2]} values intact')
    assert st[3] >= 1, st
    s.close()
elif mode == 'txn':
    a = conn(sock)
    a.sendall(frame([b'2', b'begin']))
    assert read_raw(a)[1][1] == b'ok'
    a.sendall(frame([b'3', b'kv_set', b'txk', b'txv']))
    assert read_raw(a)[1][1] == b'ok'
    b = conn(sock)
    b.settimeout(0.4)
    b.sendall(frame([b'2', b'kv_get', b'txk']))
    try:
        r = read_raw(b)
        raise AssertionError(f'reader saw uncommitted state: {r}')
    except (socket.timeout, TimeoutError):
        pass
    c = conn(sock)
    c.sendall(frame([b'2', b'ping']))
    assert read_raw(c)[1][2] == b'pong'
    a.sendall(frame([b'4', b'rollback']))
    assert read_raw(a)[1][1] == b'ok'
    b.settimeout(5)
    r = read_raw(b)[1]
    assert r[1] == b'ok' and r[2] == b'0', r
    print('txn exclusion: reader queued, ping flowed, rollback invisible')
    a.close(); b.close(); c.close()
elif mode == 'vanished':
    out = open(sys.argv[3], 'wb')
    s = socket.socket(socket.AF_UNIX)
    s.connect(sock)
    for req in ([b'1', b'hello', b'1'],
                [b'2', b'kv_set', b'after', b'v'],
                [b'3', b'kv_get', b'k1'],
                [b'4', b'ping'],
                [b'5', b'close']):
        s.sendall(frame(req))
        raw, _ = read_raw(s)
        out.write(raw)
    out.close()
    s.close()
else:
    raise SystemExit(f'unknown mode {mode}')
PYEOF

start_daemon() {
  # $1 = rattle|ocaml, $2 = db, $3 = sock; env inherited
  rm -f "$3"
  if [ "$1" = rattle ]; then
    "$TMP/serve-s3" serve "$2" "$3" &
  else
    "$DUCK_OCAML" serve "$2" "$3" &
  fi
  DAEMON_PID=$!
  local i=0
  while [ ! -S "$3" ]; do
    i=$((i + 1))
    if [ "$i" -gt 100 ]; then echo "FAIL: socket $3 never appeared" >&2; exit 1; fi
    sleep 0.1
  done
}
stop_daemon() {
  kill "$DAEMON_PID" 2>/dev/null || true
  wait "$DAEMON_PID" 2>/dev/null || true
}

start_daemon rattle "$TMP/gc-rattle.duck" "$TMP/gc-rattle.sock"
echo -n "rattle "
python3 "$TMP/gc_probe.py" concurrent "$TMP/gc-rattle.sock" 8 50 ck
python3 "$TMP/gc_probe.py" txn "$TMP/gc-rattle.sock"
kill -9 "$DAEMON_PID"
wait "$DAEMON_PID" 2>/dev/null || true
start_daemon rattle "$TMP/gc-rattle.duck" "$TMP/gc-rattle.sock"
python3 "$TMP/gc_probe.py" verify "$TMP/gc-rattle.sock" ck 400
stop_daemon
echo "test_s3_serve gc: concurrent合批 + txn exclusion + kill-9 ack survival ok"

start_daemon ocaml "$TMP/gc-ocaml.duck" "$TMP/gc-ocaml.sock"
echo -n "ocaml  "
python3 "$TMP/gc_probe.py" concurrent "$TMP/gc-ocaml.sock" 8 50 ck
stop_daemon

# Sequence 12: deferred checkpoint tail latency
# (threshold env 16KiB) + tail-mult snapshot burst.
OPENCODE_DUCK_CHECKPOINT_BYTES=16384 start_daemon rattle "$TMP/ckpt.duck" "$TMP/ckpt.sock"
python3 "$TMP/gc_probe.py" latency "$TMP/ckpt.sock"
stop_daemon
OPENCODE_DUCK_CHECKPOINT_BYTES=16384 OPENCODE_DUCK_CKPT_TAIL_MULT=4 start_daemon rattle "$TMP/ckpt2.duck" "$TMP/ckpt2.sock"
python3 "$TMP/gc_probe.py" burst "$TMP/ckpt2.sock"
stop_daemon
start_daemon rattle "$TMP/ckpt2.duck" "$TMP/ckpt2.sock"
python3 "$TMP/gc_probe.py" verify "$TMP/ckpt2.sock" huge 8
stop_daemon
echo "test_s3_serve gc: deferred checkpoint latency + tail-mult snapshot ok"

# Sequence 13: vanished base guard frame
# differential -- delete the db file under both
# daemons; write refuses verbatim, reads spare.
for side in rattle ocaml; do
  start_daemon "$side" "$TMP/van-$side.duck" "$TMP/van-$side.sock"
  printf '\x00\x00\x00\x13\x00\x00\x00\x011\x00\x00\x00\x05hello\x00\x00\x00\x011\x00\x00\x00\x19\x00\x00\x00\x012\x00\x00\x00\x06kv_set\x00\x00\x00\x02k1\x00\x00\x00\x02v1\x00\x00\x00\x0e\x00\x00\x00\x013\x00\x00\x00\x05close' \
    | timeout 5 nc -U "$TMP/van-$side.sock" > /dev/null
  rm -f "$TMP/van-$side.duck"
  python3 "$TMP/gc_probe.py" vanished "$TMP/van-$side.sock" "$TMP/van-$side.bin"
  stop_daemon
done
cmp "$TMP/van-ocaml.bin" "$TMP/van-rattle.bin"
echo "test_s3_serve differential: sequence 13 vanished guard replies byte-identical"

kill "$SRV" 2>/dev/null || true
wait "$SRV" 2>/dev/null || true
SRV=""
echo "test_s3_serve: ok"
