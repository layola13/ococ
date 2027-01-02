#!/bin/bash
# S8 differential harness skeleton: synthetic fixture only.
# Shape for later shards: (1) generate a synthetic fixture
# with the OCaml duck, (2) run the same command on the OCaml
# oracle and the Rattle build, (3) compare exit code, stdout
# and stderr byte for byte, (4) count checks. Cases where
# the S8 batch-1 slice honestly refuses what the OCaml
# serves (get/list on an existing file, serve loop) are
# asserted as documented gaps, never compared as equal.
set -u
cd "$(dirname "$0")/.."
DUCK_OCAML="${DUCK_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_main.exe}"
READER_OCAML="${READER_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_reader_main.exe}"
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CHECKS=0
fail() { echo "FAIL: $*" >&2; exit 1; }

# Build reader.rt as its own crate against the precompiled
# std (.rti roots only, same shape as rattle/build.sh; never
# pass std source roots).
"$RATTLE" build --crate-name duck_reader --output "$TMP/duck-reader-rattle" \
  --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  duck_reader=src/reader.rt,core,std 2>/dev/null \
  || fail "rattle build of src/reader.rt"
R="$TMP/duck-reader-rattle"

# Run one case on oracle and rattle; rc/stdout/stderr must
# match byte for byte. timeout guards the FIFO case.
both() {
  desc="$1"; shift
  timeout 5 "$READER_OCAML" "$@" >"$TMP/o.out" 2>"$TMP/o.err"; orc=$?
  timeout 5 "$R" "$@" >"$TMP/r.out" 2>"$TMP/r.err"; rrc=$?
  [ "$orc" = "$rrc" ] || fail "$desc: rc oracle=$orc rattle=$rrc"
  cmp -s "$TMP/o.out" "$TMP/r.out" || fail "$desc: stdout differs"
  cmp -s "$TMP/o.err" "$TMP/r.err" || fail "$desc: stderr differs"
  CHECKS=$((CHECKS + 1))
  echo "ok $CHECKS - $desc"
}

# ---- synthetic fixture: OCaml creates, both readers count ----
cat > "$TMP/synth.dump" <<'EOF'
BEGIN TRANSACTION;
CREATE TABLE "alpha" ("id","name");
INSERT INTO "alpha" VALUES (0,'n0');
INSERT INTO "alpha" VALUES (1,'n1');
INSERT INTO "alpha" VALUES (2,'n2');
INSERT INTO "alpha" VALUES (3,'n3');
INSERT INTO "alpha" VALUES (4,'n4');
CREATE TABLE "beta" ("k","v");
INSERT INTO "beta" VALUES ('k0',0);
INSERT INTO "beta" VALUES ('k1',10);
INSERT INTO "beta" VALUES ('k2',20);
COMMIT;
EOF
"$DUCK_OCAML" import "$TMP/synth.dump" "$TMP/synth.duck" >/dev/null \
  || fail "oracle import"
"$DUCK_OCAML" integrity-check "$TMP/synth.duck" | grep -qx ok \
  || fail "oracle integrity-check"
DUMP="$("$DUCK_OCAML" dump "$TMP/synth.duck")"
[ "$(echo "$DUMP" | grep -c 'INSERT INTO "alpha"')" = 5 ] || fail "dump alpha count"
[ "$(echo "$DUMP" | grep -c 'INSERT INTO "beta"')" = 3 ] || fail "dump beta count"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - synthetic fixture + dump counts (alpha 5, beta 3)"
both "open synth counts" open "$TMP/synth.duck"
grep -qx "$(printf 'alpha\t5')" "$TMP/r.out" || fail "open alpha row count"
grep -qx "$(printf 'beta\t3')" "$TMP/r.out" || fail "open beta row count"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - open counts alpha=5 beta=3"

# ---- argument parsing (exact arity shapes) ----
both "help --help" --help
both "help -h" -h
both "help help" help
both "no args" 
both "unknown command" bogus
both "open extra arg" open "$TMP/synth.duck" extra
both "open missing arg" open
both "get short" get "$TMP/synth.duck" alpha id
both "get extra arg" get "$TMP/synth.duck" alpha id 1 extra
both "list extra arg" list "$TMP/synth.duck" alpha extra
both "serve short" serve "$TMP/synth.duck"
both "help extra arg" --help extra
LONG_SOCK="$(printf 'x%.0s' $(seq 1 101))"
both "serve socket path too long" serve "$TMP/synth.duck" "$LONG_SOCK"

# ---- read-only open judgement (format classification) ----
printf 'DUCKDB8\nxyz' > "$TMP/sealed.duck"
printf 'DUCKDB9\nxyz' > "$TMP/future.duck"
printf 'DUCKDB7' > "$TMP/nonl.duck"
printf 'DUCKDB' > "$TMP/short.duck"
printf 'NOPE....' > "$TMP/bad.duck"
: > "$TMP/empty.duck"
mkdir "$TMP/dir.duck"
mkfifo "$TMP/fifo.duck"
both "open sealed DUCKDB8 refused unsupported" open "$TMP/sealed.duck"
both "open future DUCKDB9 refused unsupported" open "$TMP/future.duck"
both "open DUCKDB7 without newline unsupported" open "$TMP/nonl.duck"
both "open short DUCKDB unsupported" open "$TMP/short.duck"
both "open bad magic corrupt" open "$TMP/bad.duck"
both "open zero-byte corrupt" open "$TMP/empty.duck"
both "open directory io refusal" open "$TMP/dir.duck"
both "open fifo io refusal (no block)" open "$TMP/fifo.duck"
both "open missing is empty" open "$TMP/missing.duck"
[ ! -e "$TMP/missing.duck" ] || fail "missing file was created"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - missing file not created"
both "get missing no such table" get "$TMP/missing.duck" alpha id 1
both "list missing no such table" list "$TMP/missing.duck" alpha
both "get sealed refused" get "$TMP/sealed.duck" alpha id 1
both "list sealed refused" list "$TMP/sealed.duck" alpha
both "serve sealed refused before bind" serve "$TMP/sealed.duck" "$TMP/s.sock"
[ ! -e "$TMP/s.sock" ] || fail "socket created for sealed serve"
CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - no socket left by refused serve"

# ---- documented batch-1 gaps (honest refusal, not parity) ----
# get/list on an existing file and the serve loop need the
# S1 engine / S3 socket loop; assert the classified refusal.
gap() {
  desc="$1"; shift
  timeout 5 "$R" "$@" >"$TMP/g.out" 2>"$TMP/g.err"; grc=$?
  [ "$grc" = 1 ] || fail "$desc: gap rc=$grc"
  grep -q "duck-reader: unsupported: read-only reader: .* not yet ported in S8 batch 1" \
    "$TMP/g.err" || fail "$desc: gap message"
  CHECKS=$((CHECKS + 1)); echo "ok $CHECKS - gap: $desc"
}
gap "get existing file" get "$TMP/synth.duck" alpha id 1
gap "list existing file" list "$TMP/synth.duck" alpha
gap "serve loop" serve "$TMP/synth.duck" "$TMP/s2.sock"

echo "test_s8_reader: ok ($CHECKS checks)"
