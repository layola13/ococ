#!/bin/bash
# duck-rattle batch-4 coordinator e2e: the full
# synthetic flow through the integrated binary --
# build (.rti only) -> import-sqlite -> integrity/
# dump/pragma -> serve daemon socket write/read/FTS
# (emit_frame + nc, the test_s3_serve frame shape)
# -> kill -9 / restart recovery -> backup/vacuum/
# checkpoint -> seal/unseal/sealed-info ->
# export-sqlite verified with sqlite3 -> the same
# flow on the OCaml oracle (duck_main.exe, convert
# via main.exe duck) with normalized output diff.
# Synthetic data only; the seal key is generated
# into the environment for this run and never
# printed. Byte counts / checkpoint frame counts
# are normalized in the diff (file layout may
# differ); every other output line must match.
set -eu
cd "$(dirname "$0")/.."
DUCK_OCAML="${DUCK_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_main.exe}"
OCAML_MAIN="${OCAML_MAIN:-$HOME/workspace/ococ/_build/default/bin/main.exe}"
READER_OCAML="${READER_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_reader_main.exe}"
TMP="$(mktemp -d)"
SRV=""
cleanup() {
  if [ -n "$SRV" ]; then kill -9 "$SRV" 2>/dev/null || true; fi
  rm -rf "$TMP"
}
trap cleanup EXIT

for tool in sqlite3 nc python3; do
  if ! command -v "$tool" >/dev/null; then
    echo "test_e2e: ok (skipped: $tool missing)"
    exit 0
  fi
done

# Build against the precompiled std .rti only.
./build.sh "$TMP/duck-rattle" 2>/dev/null
"$TMP/duck-rattle" --version | grep -q duck-rattle
"$TMP/duck-rattle" --help | grep -q duck-rattle

# Frame emitter: same shape as test_s3_serve.sh.
emit_frame() {
  local payload="" f total=0
  for f in "$@"; do
    payload+=$(printf '\\x00\\x00\\x00\\x%02x%s' "${#f}" "$f")
    total=$((total + 4 + ${#f}))
  done
  printf '%b' "\\x00\\x00\\x00\\x$(printf %02x "$total")$payload"
}

# Decode reply frames to one line per frame.
decode_frames() {
  python3 -c '
import sys, struct
data = sys.stdin.buffer.read()
i = 0
while i + 4 <= len(data):
    n = struct.unpack(">I", data[i:i+4])[0]
    i += 4
    payload = data[i:i+n]
    i += n
    fields = []
    j = 0
    while j + 4 <= len(payload):
        ln = struct.unpack(">I", payload[j:j+4])[0]
        j += 4
        fields.append(payload[j:j+ln].decode("utf-8", "replace"))
        j += ln
    print("|".join(fields))
'
}

wait_socket() {
  local sock="$1" i=0
  while [ ! -S "$sock" ]; do
    i=$((i + 1))
    if [ "$i" -gt 100 ]; then
      echo "FAIL: daemon socket never appeared: $sock" >&2
      exit 1
    fi
    sleep 0.1
  done
}

# One full flow. $1 = work dir, $2 = duck binary,
# $3 = convert prefix (binary, may take a duck
# subcommand), $4 = reader binary or "".
run_flow() {
  local dir="$1" bin="$2" convert="$3" reader="$4"
  mkdir -p "$dir"
  (
    trap '[ -n "$SRV" ] && kill -9 "$SRV" 2>/dev/null; true' EXIT
    cd "$dir"
    sqlite3 s.db <<'SQL'
create table t(id integer primary key, name text, score real, data blob, note text);
insert into t values(1,'alpha',1.5,x'00ff',null),(2,'beta',2.0,x'41','hi');
create table u(k text, v integer);
insert into u values('x',10),('y',20);
SQL
    echo "== import-sqlite"
    # shellcheck disable=SC2086
    $convert import-sqlite s.db d.duck
    echo "== integrity-check"
    "$bin" integrity-check d.duck
    echo "== dump"
    "$bin" dump d.duck
    echo "== pragma"
    "$bin" pragma d.duck user_version
    "$bin" pragma d.duck journal_mode
    "$bin" pragma d.duck page_size
    "$bin" pragma d.duck integrity_check
    "$bin" pragma d.duck synchronous
    "$bin" pragma d.duck foreign_keys
    echo "== serve write/read/fts"
    "$bin" serve d.duck d.duck.sock &
    SRV=$!
    wait_socket d.duck.sock
    {
      emit_frame 1 hello 1
      emit_frame 2 create_table notes body
      emit_frame 3 row_put notes "Tthe quick brown fox"
      emit_frame 4 row_put notes "Tthe lazy dog"
      emit_frame 5 fts_create ft notes body
      emit_frame 6 fts_search ft quick
      emit_frame 7 row_list notes
      emit_frame 8 row_list t
      emit_frame 9 close
    } | timeout 10 nc -U d.duck.sock | decode_frames
    echo "== kill -9 and restart recovery"
    kill -9 "$SRV"
    wait "$SRV" 2>/dev/null || true
    SRV=""
    rm -f d.duck.sock
    "$bin" serve d.duck d.duck.sock &
    SRV=$!
    wait_socket d.duck.sock
    {
      emit_frame 1 hello 1
      emit_frame 2 row_list notes
      emit_frame 3 fts_search ft lazy
      emit_frame 4 close
    } | timeout 10 nc -U d.duck.sock | decode_frames
    echo "== stop"
    "$bin" stop d.duck
    wait "$SRV" 2>/dev/null || true
    SRV=""
    echo "== integrity after restart"
    "$bin" integrity-check d.duck
    echo "== backup/vacuum/checkpoint"
    "$bin" backup d.duck b.duck
    "$bin" vacuum d.duck
    "$bin" checkpoint d.duck
    "$bin" checkpoint d.duck truncate
    "$bin" integrity-check b.duck
    echo "== analyze/reindex on a copy"
    cp d.duck a.duck
    "$bin" analyze a.duck
    "$bin" reindex a.duck
    cat > idx.dump <<'DUMP'
BEGIN TRANSACTION;
CREATE TABLE "t" ("id","name");
INSERT INTO "t" VALUES (1,'alpha');
INSERT INTO "t" VALUES (2,'beta');
INSERT INTO "t" VALUES (3,'beta');
CREATE INDEX "idx_t_name" ON "t"("name");
COMMIT;
DUMP
    "$bin" import idx.dump idx.duck
    "$bin" analyze idx.duck
    "$bin" reindex idx.duck
    "$bin" reindex idx.duck idx_t_name
    echo "== pragma user_version write"
    "$bin" pragma idx.duck user_version=7
    "$bin" pragma idx.duck user_version
    "$bin" dump idx.duck
    echo "== fts-serve helper"
    rm -f ft.sock
    OPENCODE_DUCK_FTS_HELPER_IDLE_MS=800 "$bin" fts-serve d.duck ft.sock &
    SRV=$!
    wait_socket ft.sock
    {
      emit_frame 1 ping
      emit_frame 2 fts_list
      emit_frame 3 fts_search ft quick 10
    } | timeout 10 nc -U ft.sock | decode_frames
    wait "$SRV"
    SRV=""
    echo "fts-serve idle exit ok"
    echo "== recover"
    "$bin" recover d.duck r.duck
    "$bin" integrity-check r.duck
    echo "== seal/unseal"
    cp d.duck seal.duck
    OPENCODE_DUCK_SEALED_MODE=user-key "$bin" seal seal.duck
    "$bin" sealed-info seal.duck
    "$bin" unseal seal.duck
    "$bin" integrity-check seal.duck
    "$bin" dump seal.duck > seal.dump
    "$bin" dump d.duck > plain.dump
    cmp seal.dump plain.dump && echo "seal roundtrip dump identical"
    echo "== export-sqlite"
    # shellcheck disable=SC2086
    $convert export-sqlite b.duck out.db
    sqlite3 out.db "pragma integrity_check;" \
      "select * from t order by id;" \
      "select * from u order by k;" \
      "select * from notes;"
    sqlite3 out.db ".schema t"
    if [ -n "$reader" ]; then
      echo "== reader open/list/get"
      # shellcheck disable=SC2086
      $reader open d.duck
      # shellcheck disable=SC2086
      $reader list d.duck u
      # shellcheck disable=SC2086
      $reader get d.duck u k x
    fi
    echo "== error shapes"
    "$bin" boguscmd x 2>&1 | head -1 || true
    "$bin" dump missing.duck 2>&1 || true
    "$bin" pragma d.duck pragma_list 2>&1 || true
    "$bin" truncate-invalid-tail d.duck 2>&1 || true
    "$bin" recover d.duck r.duck 2>&1 || true
    "$bin" checkpoint d.duck bogus 2>&1 || true
    "$bin" analyze d.duck nosuchtable 2>&1 || true
  )
}

# Seal key: generated per run, environment only.
OPENCODE_DUCK_KEY="$(head -c 18 /dev/urandom | od -An -tx1 | tr -d ' \n')"
export OPENCODE_DUCK_KEY

run_flow "$TMP/rattle" "$TMP/duck-rattle" "$TMP/duck-rattle" \
  "$TMP/duck-rattle reader" > "$TMP/rattle.log" 2>&1 || {
  cat "$TMP/rattle.log" >&2
  echo "FAIL: rattle flow" >&2
  exit 1
}
cat "$TMP/rattle.log"
grep -q "seal roundtrip dump identical" "$TMP/rattle.log"
grep -q "import-sqlite tables=2 rows=4" "$TMP/rattle.log"
grep -q "export-sqlite tables=" "$TMP/rattle.log"

if [ ! -x "$DUCK_OCAML" ] || [ ! -x "$OCAML_MAIN" ]; then
  echo "test_e2e: ok (OCaml differential skipped: oracle missing)"
  exit 0
fi

READER_CMD=""
if [ -x "$READER_OCAML" ]; then
  READER_CMD="$READER_OCAML"
fi
# The rattle reader surface is prefixed
# (reader-open/...); the OCaml reader binary takes
# bare subcommands. run_flow appends the subcommand
# to $4, so adapt: rattle side used
# "duck-rattle reader" above -- rewrite its log
# labels are identical either way because the
# subcommand names in output do not appear.
run_flow "$TMP/ocaml" "$DUCK_OCAML" "$OCAML_MAIN duck" \
  "$READER_CMD" > "$TMP/ocaml.log" 2>&1 || {
  cat "$TMP/ocaml.log" >&2
  echo "FAIL: ocaml flow" >&2
  exit 1
}

normalize() {
  sed -E \
    -e 's/[0-9]+ -> [0-9]+ bytes \(reclaimed -?[0-9]+\)/N -> N bytes (reclaimed N)/' \
    -e 's/backup ([0-9]+ tables [0-9]+ rows) [0-9]+ bytes/backup \1 N bytes/' \
    -e 's/plaintext bytes=[0-9]+/plaintext bytes=N/' \
    -e 's/frames=[0-9]+ compressed=[0-9]+ bytes=[0-9]+/frames=N compressed=N bytes=N/' \
    -e 's/journal_frames=[0-9]+ journal_bytes=[0-9]+ torn_bytes=[0-9]+/journal_frames=N journal_bytes=N torn_bytes=N/' \
    -e 's/^[0-9]+\|[0-9]+\|[0-9]+$/checkpoint-row/' \
    "$1"
}
normalize "$TMP/rattle.log" > "$TMP/rattle.norm"
normalize "$TMP/ocaml.log" > "$TMP/ocaml.norm"
if ! diff --text -u "$TMP/ocaml.norm" "$TMP/rattle.norm" > "$TMP/diff.out"; then
  cat "$TMP/diff.out" >&2
  echo "FAIL: e2e differential vs OCaml duck_main" >&2
  exit 1
fi
echo "test_e2e: ok (rattle flow + OCaml differential identical after byte-count normalization)"
