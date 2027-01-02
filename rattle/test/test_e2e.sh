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
# Synthetic tails follow: WAL/journal, external+
# contentless fts5 + search, schema-from
# normalization, integrity multi-issue + recover
# salvage, byte-exact vs the OCaml oracle.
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


# ---- synthetic tails: WAL import, external +
# contentless fts5 import + search, schema-from
# normalization, integrity multi-issue + recover
# salvage. Fixtures are built once (synthetic
# only) and copied to both sides, so the OCaml
# differential below is byte-exact with no
# normalization. ----
FIX="$TMP/fixtures"
mkdir -p "$FIX"
python3 - "$FIX" <<'PYEOF'
import os, shutil, sqlite3, sys
fix = sys.argv[1]
# Non-empty WAL: newest state lives only in -wal.
con = sqlite3.connect(os.path.join(fix, "wal.db"))
con.execute("PRAGMA journal_mode=WAL")
con.execute("CREATE TABLE t(id INTEGER PRIMARY KEY, v TEXT)")
con.execute("INSERT INTO t VALUES(1,'base')")
con.commit()
con.execute("PRAGMA wal_checkpoint(TRUNCATE)")
con.execute("INSERT INTO t VALUES(2,'in-wal')")
con.execute("UPDATE t SET v='wal-updated' WHERE id=1")
con.commit()
shutil.copy(os.path.join(fix, "wal.db"),
            os.path.join(fix, "base.db"))
shutil.copy(os.path.join(fix, "wal.db-wal"),
            os.path.join(fix, "base.db-wal"))
assert os.path.getsize(os.path.join(fix, "base.db-wal")) > 32
con.close()
# Rollback journal present: refusal fixture.
shutil.copy(os.path.join(fix, "base.db"),
            os.path.join(fix, "j.db"))
open(os.path.join(fix, "j.db-journal"), "wb").write(b"x")
# Empty -wal beside the base: too short, as OCaml.
shutil.copy(os.path.join(fix, "base.db"),
            os.path.join(fix, "empty.db"))
open(os.path.join(fix, "empty.db-wal"), "wb").close()
PYEOF
sqlite3 "$FIX/f.db" <<'SQL'
create table src(id integer primary key, title text, body text);
insert into src values(2,'beta title','second body'),(1,'alpha title','first body'),(3,'gamma','third');
create virtual table ft using fts5(title, body, content='src', content_rowid='id');
insert into ft(ft) values('rebuild');
create virtual table cl using fts5(a, b, content='');
insert into cl(rowid,a,b) values(1,'red fox jumps','blue sky'),(2,'red hen',''),(3,'','sky high');
create virtual table cf using fts5(x);
insert into cf(rowid,x) values(1,'hello world'),(2,'hello duck');
create virtual table bad using fts5(nosuch, content='src');
SQL
sqlite3 "$FIX/schema.db" <<'SQL'
CREATE TABLE author(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, bio VARCHAR(40) DEFAULT 'n/a', score INTEGER DEFAULT 15);
CREATE INDEX author_score_ix ON author("score" DESC);
CREATE TABLE book(isbn TEXT, author_id INTEGER NOT NULL, title TEXT DEFAULT 'untitled');
SQL
sqlite3 "$FIX/data.db" <<'SQL'
create table author(id integer, name text, bio text, score integer);
insert into author values(1,'ada',null,30),(2,'bob','x',10),(3,'cy','y',30);
create table book(isbn text, author_id integer, title text);
insert into book values('978',1,'T'),('979',2,null);
create table extra(a text);
insert into extra values('e1');
SQL
cat > "$FIX/in.dump" <<'DUMP'
BEGIN TRANSACTION;
CREATE TABLE "alpha" ("id","v");
INSERT INTO "alpha" VALUES (1,'a1');
INSERT INTO "alpha" VALUES (2,'a2');
CREATE TABLE "beta" ("id","v");
INSERT INTO "beta" VALUES (1,'b1');
CREATE TABLE "gamma" ("id","v");
INSERT INTO "gamma" VALUES (1,'g1');
INSERT INTO "gamma" VALUES (2,'g2');
COMMIT;
DUMP
"$TMP/duck-rattle" import "$FIX/in.dump" "$FIX/good.duck" >/dev/null
python3 - "$FIX" <<'PYEOF'
import os, struct, sys
fix = sys.argv[1]
data = bytearray(open(os.path.join(fix, "good.duck"), "rb").read())
def u32(buf, p):
    return struct.unpack(">I", buf[p:p+4])[0]
pos = 8
pos += 4 + u32(data, pos) + 8          # header frame
dlen = u32(data, pos); pos += 4
d = data[pos:pos+dlen]
o = 1 + 8                              # 'G' + snapshot_end
nt = u32(d, o); o += 4
for _ in range(nt):
    n = u32(d, o); o += 4
    name = d[o:o+n].decode(); o += n
    nc = u32(d, o); o += 4
    for _ in range(nc):
        n = u32(d, o); o += 4 + n
    o += 4                             # row count
    ns = u32(d, o); o += 4
    for _ in range(ns):
        off = struct.unpack(">Q", d[o:o+8])[0]; o += 8
        o += 12
        chunks = u32(d, o - 4)
        o += chunks * 8
        if name in ("alpha", "beta"):
            data[off + 10] ^= 0xff
open(os.path.join(fix, "corrupt.duck"), "wb").write(data)
PYEOF

run_synth() {
  local dir="$1" bin="$2" convert="$3"
  mkdir -p "$dir"
  (
    trap '[ -n "$SRV" ] && kill -9 "$SRV" 2>/dev/null; true' EXIT
    cd "$dir"
    cp "$FIX/base.db" "$FIX/base.db-wal" "$FIX/j.db" \
      "$FIX/j.db-journal" "$FIX/empty.db" \
      "$FIX/empty.db-wal" "$FIX/f.db" "$FIX/schema.db" \
      "$FIX/data.db" "$FIX/corrupt.duck" .
    echo "== wal non-empty import"
    # shellcheck disable=SC2086
    $convert import-sqlite base.db w.duck
    "$bin" dump w.duck
    echo "== rollback journal refusal"
    set +e
    # shellcheck disable=SC2086
    $convert import-sqlite j.db j.duck 2>&1
    echo "journal import rc=$?"
    # shellcheck disable=SC2086
    $convert import-sqlite empty.db e.duck 2>&1
    echo "empty wal import rc=$?"
    set -e
    echo "== external+contentless fts5 import"
    # shellcheck disable=SC2086
    $convert import-sqlite f.db f.duck
    "$bin" dump f.duck
    echo "== search after import"
    "$bin" serve f.duck f.duck.sock &
    SRV=$!
    wait_socket f.duck.sock
    {
      emit_frame 1 hello 1
      emit_frame 2 fts_create ftx ft body
      emit_frame 3 fts_search ftx first
      emit_frame 4 fts_create clx cl a
      emit_frame 5 fts_search clx fox
      emit_frame 6 fts_search clx red
      emit_frame 7 close
    } | timeout 10 nc -U f.duck.sock | decode_frames
    "$bin" stop f.duck
    wait "$SRV" 2>/dev/null || true
    SRV=""
    echo "== schema-from normalization"
    # shellcheck disable=SC2086
    $convert import-sqlite data.db d.duck
    # shellcheck disable=SC2086
    $convert export-sqlite d.duck out.db --schema-from schema.db
    sqlite3 out.db ".schema" "pragma integrity_check;" \
      "select * from author order by id;" \
      "select * from book;" "select * from extra;" \
      "select id from author where score >= 10 order by score desc, id;"
    sqlite3 out.db \
      "insert into author(id,name) values(9,'new');" \
      "select bio, score from author where id=9;"
    set +e
    sqlite3 out.db \
      "insert into author(id,name) values(10,'ada');" 2>&1
    echo "duplicate unique rc=$?"
    set -e
    echo "== integrity multi-issue + recover salvage"
    set +e
    "$bin" integrity-check corrupt.duck 2>&1
    echo "integrity rc=$?"
    "$bin" pragma corrupt.duck integrity_check 2>&1
    echo "pragma integrity rc=$?"
    set -e
    "$bin" recover corrupt.duck rec.duck
    "$bin" integrity-check rec.duck
    "$bin" dump rec.duck
  )
}

run_synth "$TMP/synth-rattle" "$TMP/duck-rattle" \
  "$TMP/duck-rattle" > "$TMP/synth-rattle.log" 2>&1 || {
  cat "$TMP/synth-rattle.log" >&2
  echo "FAIL: rattle synth flow" >&2
  exit 1
}
cat "$TMP/synth-rattle.log"
grep -q "wal-updated" "$TMP/synth-rattle.log"
grep -q "rollback journal present" "$TMP/synth-rattle.log"
grep -q "wal file too short" "$TMP/synth-rattle.log"
grep -q "import-sqlite tables=8 rows=14 float_cells=0 shadow_tables=13 skipped=1" "$TMP/synth-rattle.log"
grep -q "red fox jumps" "$TMP/synth-rattle.log"
grep -q "author_name_unique_idx" "$TMP/synth-rattle.log"
grep -q "export-sqlite tables=3 rows=6 indexes=2" "$TMP/synth-rattle.log"
[ "$(grep -c 'frame checksum mismatch' "$TMP/synth-rattle.log")" -ge 4 ]
grep -q "recovered 2 rows into rec.duck" "$TMP/synth-rattle.log"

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
run_synth "$TMP/synth-ocaml" "$DUCK_OCAML" \
  "$OCAML_MAIN duck" > "$TMP/synth-ocaml.log" 2>&1 || {
  cat "$TMP/synth-ocaml.log" >&2
  echo "FAIL: ocaml synth flow" >&2
  exit 1
}
if ! diff --text -u "$TMP/synth-ocaml.log" \
    "$TMP/synth-rattle.log" > "$TMP/synth-diff.out"; then
  cat "$TMP/synth-diff.out" >&2
  echo "FAIL: synth differential vs OCaml oracle" >&2
  exit 1
fi
echo "test_e2e: ok (rattle flow + synth tails, OCaml differential identical)"
