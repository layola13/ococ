#!/bin/bash
# Synthetic differential test: OCaml duck creates the file,
# duck-rattle reads header/directory; counts must match the
# OCaml dump oracle. Synthetic data only.
set -eu
cd "$(dirname "$0")/.."
DUCK_OCAML="${DUCK_OCAML:-$HOME/workspace/ococ/_build/default/bin/duck_main.exe}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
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
"$DUCK_OCAML" import "$TMP/synth.dump" "$TMP/synth.duck" >/dev/null
"$DUCK_OCAML" integrity-check "$TMP/synth.duck" | grep -qx ok
./build.sh "$TMP/duck-rattle" 2>/dev/null
"$TMP/duck-rattle" --help | grep -q "duck-rattle"
"$TMP/duck-rattle" --version | grep -q "duck-rattle"
OUT="$("$TMP/duck-rattle" info "$TMP/synth.duck")"
echo "$OUT"
echo "$OUT" | grep -qx "format DUCKDB7"
echo "$OUT" | grep -qx "tables 2"
echo "$OUT" | grep -qx "table alpha columns id,name rows 5 segments 1"
echo "$OUT" | grep -qx "table beta columns k,v rows 3 segments 1"
echo "$OUT" | grep -qx "total_rows 8"
# OCaml oracle: dump row counts agree
DUMP="$("$DUCK_OCAML" dump "$TMP/synth.duck")"
[ "$(echo "$DUMP" | grep -c 'INSERT INTO "alpha"')" = 5 ]
[ "$(echo "$DUMP" | grep -c 'INSERT INTO "beta"')" = 3 ]
# Bad magic refuses honestly
printf 'NOPE' > "$TMP/bad.duck"
if "$TMP/duck-rattle" info "$TMP/bad.duck" 2>/dev/null; then
  echo "FAIL: bad magic accepted" >&2; exit 1
fi
echo "test_info: ok"
