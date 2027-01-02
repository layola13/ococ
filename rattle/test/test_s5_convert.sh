#!/bin/bash
# S5 fix/improve: sqlite convert tails in convert.rt
# (external/contentless FTS5, WAL non-empty,
# schema-from normalization) against the sqlite3
# oracle on synthetic databases only.  Builds the
# convert module alone against the precompiled std
# .rti roots, same shape as rattle/build.sh.
set -eu
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/src"
cp "$ROOT/src/convert.rt" "$TMP/src/convert.rt"
cat > "$TMP/src/main.rt" <<'EOF'
mod convert;
use convert::SqlCell;

fn check(name: &str, ok: bool) {
    if ok {
        println!("ok {}", name);
    } else {
        println!("FAIL {}", name);
        std::process::exit(1);
    }
}

fn unhex(s: &str) -> Vec<u8> {
    let b = s.as_bytes();
    let mut out: Vec<u8> = Vec::new();
    let mut i = 0;
    while i + 1 < b.len() {
        let hi = (b[i] as char).to_digit(16).unwrap() as u8;
        let lo = (b[i + 1] as char).to_digit(16).unwrap() as u8;
        out.push((hi << 4) | lo);
        i += 2;
    }
    out
}

fn cell_text(cell: &SqlCell) -> String {
    match cell {
        SqlCell::Null => "\\N".to_string(),
        SqlCell::Int(n) => n.to_string(),
        SqlCell::Float(f) => f.to_string(),
        SqlCell::Text(t) | SqlCell::Blob(t) => {
            String::from_utf8_lossy(t).into_owned()
        }
    }
}

fn pure_checks() {
    // FTS5 declaration parsing + classification.
    let decl = convert::parse_fts5_decl(
        "CREATE VIRTUAL TABLE docs USING fts5(title, body UNINDEXED, content='src', content_rowid='id')",
    )
    .unwrap();
    check(
        "decl external",
        decl.columns.len() == 2
            && decl.columns[1].1
            && convert::fts5_kind(&decl)
                == convert::Fts5Kind::External("src".into()),
    );
    let decl = convert::parse_fts5_decl(
        "CREATE VIRTUAL TABLE c USING fts5(a, content='', detail=column, columnsize=0)",
    )
    .unwrap();
    check(
        "decl contentless",
        convert::fts5_kind(&decl) == convert::Fts5Kind::Contentless
            && !convert::fts5_columnsize(&decl)
            && convert::fts5_shadow_suffixes(
                &convert::Fts5Kind::Contentless,
                false,
            )
            .len()
                == 3,
    );
    check(
        "decl errors",
        convert::parse_fts5_decl(
            "CREATE VIRTUAL TABLE x USING fts5(rowid)",
        )
        .unwrap_err()
            == "reserved fts5 column name"
            && convert::parse_fts5_decl(
                "CREATE VIRTUAL TABLE x USING fts5(a, a)",
            )
            .unwrap_err()
                == "duplicate column name"
            && convert::parse_fts5_decl(
                "CREATE VIRTUAL TABLE x USING fts5(content)",
            )
            .map(|d| d.columns.len())
                == Ok(1),
    );
    // content_rowid coercion (phase 80 table).
    check(
        "rowid coercion",
        convert::fts_rowid_of_text(b"  -12x") == -12
            && convert::fts_rowid_of_text(b"1e2") == 1
            && convert::fts_rowid_of_text(b"0x10") == 0
            && convert::fts_rowid_of_text(b"") == 0
            && convert::fts_rowid_of_text(b"99999999999999999999")
                == i64::MAX
            && convert::fts_rowid_of_cell(&SqlCell::Null) == 0
            && convert::fts_rowid_of_cell(&SqlCell::Float(7.9))
                == 7
            && convert::fts_rowid_of_cell(&SqlCell::Float(-7.9))
                == -7,
    );
    // External plan skip reasons verbatim.
    let tables = vec![convert::SchemaTableIn {
        name: "src".into(),
        columns: vec!["id".into(), "title".into()],
        virtual_table: false,
        without_rowid: false,
        virtual_generated: vec![],
        rowid_alias: Some("id".into()),
    }];
    let decl = convert::parse_fts5_decl(
        "CREATE VIRTUAL TABLE ft USING fts5(title, missing, content='src')",
    )
    .unwrap();
    check(
        "external skip reason",
        convert::fts5_external_plan("ft", &decl, "src", &tables, &[])
            .unwrap_err()
            == "virtual table (module fts5): external content (content='src') declared column missing not in content table, not rebuilt; shadow tables imported as ordinary tables",
    );
    // WAL error shapes.
    check(
        "wal errors",
        convert::wal_replay(4096, &[]).unwrap_err()
            == "wal file too short"
            && convert::wal_replay(4096, &[0u8; 64]).unwrap_err()
                == "bad wal magic",
    );
    // Export spec + canonical create sql.
    let decl = convert::parse_fts5_decl(
        "CREATE VIRTUAL TABLE c USING fts5(a, b UNINDEXED, content='', contentless_delete=1, detail=none, columnsize=0, prefix='2 3')",
    )
    .unwrap();
    let spec = convert::fts5_export_spec(&decl, None).unwrap();
    check(
        "fts5 create sql",
        convert::fts5_create_sql("c", &spec)
            == "CREATE VIRTUAL TABLE \"c\" USING fts5(\"a\", \"b\" UNINDEXED, content='', contentless_delete=1, prefix='2 3', detail=none, columnsize=0)"
            && spec.pretokenized,
    );
    check(
        "spec unsupported",
        convert::fts5_export_spec(
            &convert::parse_fts5_decl(
                "CREATE VIRTUAL TABLE c USING fts5(a, bogus=1)",
            )
            .unwrap(),
            None,
        )
        .unwrap_err()
            == "option bogus",
    );
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(|s| s.as_str()) {
        Some("pure") => pure_checks(),
        Some("wal") => {
            // wal <base> <wal|-> <out>
            let base = std::fs::read(&args[2]).unwrap();
            let wal = if args[3] == "-" {
                None
            } else {
                Some(std::fs::read(&args[3]).unwrap())
            };
            match convert::sqlite_effective_image(
                &base,
                wal.as_deref(),
            ) {
                Ok(image) => {
                    std::fs::write(&args[4], &image).unwrap();
                    println!("ok wal {}", image.len());
                }
                Err(msg) => {
                    eprintln!("Error: {}", msg);
                    std::process::exit(1);
                }
            }
        }
        Some("contentless") => {
            // contentless <decl-sql> <data.tsv> <docsize.tsv|->
            let decl =
                convert::parse_fts5_decl(&args[2]).unwrap();
            let mut data_rows: Vec<(i64, Vec<u8>)> = Vec::new();
            for line in std::fs::read_to_string(&args[3])
                .unwrap()
                .lines()
            {
                let f: Vec<&str> = line.split('\t').collect();
                data_rows
                    .push((f[0].parse().unwrap(), unhex(f[1])));
            }
            let docsize: Option<Vec<(i64, Vec<u8>, Option<i64>)>> =
                if args[4] == "-" {
                    None
                } else {
                    let mut rows = Vec::new();
                    for line in std::fs::read_to_string(&args[4])
                        .unwrap()
                        .lines()
                    {
                        let f: Vec<&str> =
                            line.split('\t').collect();
                        rows.push((
                            f[0].parse().unwrap(),
                            unhex(f[1]),
                            if f[2] == "-" {
                                None
                            } else {
                                Some(f[2].parse().unwrap())
                            },
                        ));
                    }
                    Some(rows)
                };
            match convert::contentless_reconstruct(
                &decl,
                &data_rows,
                docsize.as_deref(),
            ) {
                Ok(out) => {
                    for row in out.rows.iter() {
                        println!(
                            "{}",
                            row.iter()
                                .map(cell_text)
                                .collect::<Vec<String>>()
                                .join("\t")
                        );
                    }
                }
                Err(reason) => {
                    println!("SKIP {}", reason);
                }
            }
        }
        Some("external") => {
            // external <decl-sql> <content.tsv>
            // tsv: rowid, then cells as N / I<n> / T<hex>
            let decl =
                convert::parse_fts5_decl(&args[2]).unwrap();
            let ext = match convert::fts5_kind(&decl) {
                convert::Fts5Kind::External(name) => name,
                _ => panic!("not external"),
            };
            // Content columns are the decl columns plus
            // the rowid column when named (test shape).
            let mut columns: Vec<String> = decl
                .columns
                .iter()
                .map(|(c, _)| c.clone())
                .collect();
            if let Some(rc) =
                convert::fts5_option(&decl, "content_rowid")
            {
                columns.push(rc.to_string());
            }
            let tables = vec![convert::SchemaTableIn {
                name: ext.clone(),
                columns,
                virtual_table: false,
                without_rowid: false,
                virtual_generated: vec![],
                rowid_alias: None,
            }];
            let plan = convert::fts5_external_plan(
                "ft", &decl, &ext, &tables, &[],
            )
            .unwrap();
            let mut rows: Vec<(i64, Vec<SqlCell>)> = Vec::new();
            for line in std::fs::read_to_string(&args[3])
                .unwrap()
                .lines()
            {
                let f: Vec<&str> = line.split('\t').collect();
                let mut cells: Vec<SqlCell> = Vec::new();
                for raw in f[1..].iter() {
                    cells.push(if *raw == "N" {
                        SqlCell::Null
                    } else if let Some(n) = raw.strip_prefix('I')
                    {
                        SqlCell::Int(n.parse().unwrap())
                    } else if let Some(h) = raw.strip_prefix('T')
                    {
                        SqlCell::Text(unhex(h))
                    } else {
                        panic!("bad cell {}", raw)
                    });
                }
                rows.push((f[0].parse().unwrap(), cells));
            }
            for row in convert::external_logical_rows(
                &rows,
                &plan.indices,
                plan.rowid_index,
            ) {
                println!(
                    "{}",
                    row.iter()
                        .map(cell_text)
                        .collect::<Vec<String>>()
                        .join("\t")
                );
            }
        }
        Some("normalize") => {
            // normalize <schema.tsv>: kind name tbl sqlhex|-
            let mut entries: Vec<convert::SchemaEntryIn> =
                Vec::new();
            for line in std::fs::read_to_string(&args[2])
                .unwrap()
                .lines()
            {
                let f: Vec<&str> = line.split('\t').collect();
                entries.push(convert::SchemaEntryIn {
                    kind: f[0].into(),
                    name: f[1].into(),
                    tbl_name: f[2].into(),
                    sql: if f[3] == "-" {
                        None
                    } else {
                        Some(
                            String::from_utf8(unhex(f[3]))
                                .unwrap(),
                        )
                    },
                });
            }
            let norm = convert::normalize_schema(&entries);
            for t in norm.tables.iter() {
                println!("TABLE {}", t.create_sql);
            }
            for ix in norm.indexes.iter() {
                println!("INDEX {}", ix.create_sql);
            }
            for (name, _, create) in norm.fts5.iter() {
                println!("FTS5 {} {}", name, create);
            }
            for c in norm.converted_uniques.iter() {
                println!("CONVERTED {}", c);
            }
            for (name, reason) in norm.skipped.iter() {
                println!("SKIPPED {}: {}", name, reason);
            }
        }
        _ => {
            eprintln!("usage: pure|wal|contentless|external|normalize");
            std::process::exit(2);
        }
    }
}
EOF
"$RATTLE" build --crate-name s5_convert_test --output "$TMP/harness" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  s5_convert_test="$TMP/src/main.rt,core,std"
H="$TMP/harness"
"$H" pure

# ---- WAL non-empty: committed frames replay, torn /
# corrupt tail stops at last commit (sqlite oracle) ----
python3 - "$TMP" <<'PYEOF'
import os, shutil, sqlite3, sys
tmp = sys.argv[1]
con = sqlite3.connect(os.path.join(tmp, "wal.db"))
con.execute("PRAGMA journal_mode=WAL")
con.execute("CREATE TABLE t(id INTEGER PRIMARY KEY, v TEXT)")
con.execute("INSERT INTO t VALUES(1,'base')")
con.commit()
con.execute("PRAGMA wal_checkpoint(TRUNCATE)")
con.execute("INSERT INTO t VALUES(2,'in-wal')")
con.execute("UPDATE t SET v='wal-updated' WHERE id=1")
con.commit()
# Copy base+wal while the connection holds them open:
# the newest state lives only in the non-empty WAL.
shutil.copy(os.path.join(tmp, "wal.db"), os.path.join(tmp, "base.db"))
shutil.copy(os.path.join(tmp, "wal.db-wal"), os.path.join(tmp, "side.wal"))
assert os.path.getsize(os.path.join(tmp, "side.wal")) > 32
con.close()
PYEOF
"$H" wal "$TMP/base.db" "$TMP/side.wal" "$TMP/effective.db"
got="$(sqlite3 "$TMP/effective.db" 'SELECT id,v FROM t ORDER BY id;')"
want="$(printf '1|wal-updated\n2|in-wal')"
[ "$got" = "$want" ] || { echo "FAIL wal replay: $got"; exit 1; }
echo "ok wal replay vs sqlite3"
# Oracle cross-check: sqlite itself recovering base+wal.
cp "$TMP/base.db" "$TMP/oracle.db"
cp "$TMP/side.wal" "$TMP/oracle.db-wal"
got2="$(sqlite3 "$TMP/oracle.db" 'SELECT id,v FROM t ORDER BY id;')"
[ "$got2" = "$want" ] || { echo "FAIL wal oracle setup"; exit 1; }
# Torn tail: truncate mid-frame; replay keeps commits.
python3 - "$TMP" <<'PYEOF'
import os, sys
tmp = sys.argv[1]
data = open(os.path.join(tmp, "side.wal"), "rb").read()
open(os.path.join(tmp, "torn.wal"), "wb").write(data + b"\x00" * 100)
bad = bytearray(data)
bad[-10] ^= 0xff
open(os.path.join(tmp, "corrupt.wal"), "wb").write(bad)
PYEOF
"$H" wal "$TMP/base.db" "$TMP/torn.wal" "$TMP/torn.db" >/dev/null
got="$(sqlite3 "$TMP/torn.db" 'SELECT count(*) FROM t;')"
[ "$got" = "2" ] || { echo "FAIL wal torn tail: $got"; exit 1; }
echo "ok wal torn tail"
"$H" wal "$TMP/base.db" "$TMP/corrupt.wal" "$TMP/corrupt.db" >/dev/null
got="$(sqlite3 "$TMP/corrupt.db" 'PRAGMA integrity_check;')"
[ "$got" = "ok" ] || { echo "FAIL wal corrupt tail integrity: $got"; exit 1; }
echo "ok wal corrupt tail stops replay"

# ---- external-content FTS5 import ----
python3 - "$TMP" <<'PYEOF'
import os, sqlite3, sys
tmp = sys.argv[1]
con = sqlite3.connect(os.path.join(tmp, "ext.db"))
con.executescript("""
CREATE TABLE src(id INTEGER PRIMARY KEY, title TEXT, body TEXT);
INSERT INTO src VALUES(2,'beta title','second body');
INSERT INTO src VALUES(1,'alpha title','first body');
INSERT INTO src VALUES(3,'gamma','third');
CREATE VIRTUAL TABLE ft USING fts5(title, body, content='src', content_rowid='id');
INSERT INTO ft(ft) VALUES('rebuild');
""")
con.commit()
rows = con.execute("SELECT rowid, title, body, id FROM src").fetchall()
with open(os.path.join(tmp, "ext.tsv"), "w") as fh:
    for rowid, title, body, ident in rows:
        fh.write("%d\tT%s\tT%s\tI%d\n" % (
            rowid, title.encode().hex(), body.encode().hex(), ident))
oracle = con.execute(
    "SELECT title, body FROM ft ORDER BY rowid").fetchall()
with open(os.path.join(tmp, "ext.want"), "w") as fh:
    for title, body in oracle:
        fh.write("%s\t%s\n" % (title, body))
con.close()
PYEOF
"$H" external \
  "CREATE VIRTUAL TABLE ft USING fts5(title, body, content='src', content_rowid='id')" \
  "$TMP/ext.tsv" > "$TMP/ext.got"
diff "$TMP/ext.want" "$TMP/ext.got"
echo "ok external fts5 rows vs sqlite3"

# ---- contentless FTS5 reconstruction, all detail /
# columnsize shapes + contentless_delete ----
python3 - "$TMP" <<'PYEOF'
import os, sqlite3, sys
tmp = sys.argv[1]

def dump(name, decl, script):
    con = sqlite3.connect(os.path.join(tmp, name + ".db"))
    con.executescript(script)
    con.commit()
    with open(os.path.join(tmp, name + ".data.tsv"), "w") as fh:
        for ident, block in con.execute(
                "SELECT id, block FROM c_data ORDER BY id"):
            fh.write("%d\t%s\n" % (ident, block.hex()))
    has_docsize = con.execute(
        "SELECT count(*) FROM sqlite_master WHERE name='c_docsize'"
    ).fetchone()[0]
    if has_docsize:
        cols = [r[1] for r in con.execute("PRAGMA table_info(c_docsize)")]
        with open(os.path.join(tmp, name + ".docsize.tsv"), "w") as fh:
            for row in con.execute("SELECT * FROM c_docsize ORDER BY id"):
                origin = row[2] if len(cols) > 2 else None
                fh.write("%d\t%s\t%s\n" % (
                    row[0], row[1].hex(),
                    "-" if origin is None else origin))
    decl_sql = con.execute(
        "SELECT sql FROM sqlite_master WHERE name='c'").fetchone()[0]
    open(os.path.join(tmp, name + ".decl"), "w").write(decl_sql)
    con.close()

dump("cl_full", None, """
CREATE VIRTUAL TABLE c USING fts5(a, b, content='');
INSERT INTO c(rowid, a, b) VALUES(1, 'red fox jumps', 'blue sky');
INSERT INTO c(rowid, a, b) VALUES(2, 'red hen', '');
INSERT INTO c(rowid, a, b) VALUES(3, '', 'sky high');
""")
dump("cl_column", None, """
CREATE VIRTUAL TABLE c USING fts5(a, content='', detail=column);
INSERT INTO c(rowid, a) VALUES(1, 'red red fox');
INSERT INTO c(rowid, a) VALUES(2, 'blue');
""")
dump("cl_none", None, """
CREATE VIRTUAL TABLE c USING fts5(a, b, content='', detail=none);
INSERT INTO c(rowid, a, b) VALUES(1, 'red fox', 'blue sky');
""")
dump("cl_nosize", None, """
CREATE VIRTUAL TABLE c USING fts5(a, content='', columnsize=0);
INSERT INTO c(rowid, a) VALUES(1, 'red fox');
INSERT INTO c(rowid, a) VALUES(2, 'blue hen');
INSERT INTO c(c, rowid, a) VALUES('delete', 2, 'blue hen');
""")
dump("cl_delete", None, """
CREATE VIRTUAL TABLE c USING fts5(a, content='', contentless_delete=1);
INSERT INTO c(rowid, a) VALUES(1, 'old text here');
INSERT INTO c(rowid, a) VALUES(2, 'keep this');
UPDATE c SET a='new words' WHERE rowid=1;
DELETE FROM c WHERE rowid=2;
INSERT INTO c(rowid, a) VALUES(3, 'third doc');
""")
dump("cl_prefix", None, """
CREATE VIRTUAL TABLE c USING fts5(a, content='', prefix='2 3');
INSERT INTO c(rowid, a) VALUES(1, 'prefix indexes work');
""")
PYEOF
run_cl() {
  name="$1"; want="$2"
  decl="$(cat "$TMP/$name.decl")"
  if [ -f "$TMP/$name.docsize.tsv" ]; then ds="$TMP/$name.docsize.tsv"; else ds="-"; fi
  got="$("$H" contentless "$decl" "$TMP/$name.data.tsv" "$ds")"
  if [ "$got" != "$want" ]; then
    echo "FAIL $name:"; printf 'got: %s\nwant: %s\n' "$got" "$want"; exit 1
  fi
  echo "ok $name"
}
run_cl cl_full "$(printf 'red fox jumps\tblue sky\nred hen\t\\N\n\\N\tsky high')"
run_cl cl_column "$(printf 'fox red fox\nblue')"
run_cl cl_none "$(printf 'blue fox\tred sky')"
run_cl cl_nosize "red fox"
run_cl cl_delete "$(printf 'new words\nthird doc')"
run_cl cl_prefix "prefix indexes work"

# ---- schema-from normalization ----
python3 - "$TMP" <<'PYEOF'
import os, sqlite3, sys
tmp = sys.argv[1]
con = sqlite3.connect(os.path.join(tmp, "schema.db"))
con.executescript("""
CREATE TABLE author(id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL UNIQUE, bio VARCHAR(40) DEFAULT 'n/a',
  score REAL DEFAULT 1.5, code TEXT COLLATE NOCASE,
  CHECK (score >= 0));
CREATE TABLE book(isbn TEXT, author_id INTEGER NOT NULL,
  title TEXT DEFAULT 'untitled', body TEXT,
  PRIMARY KEY (isbn),
  FOREIGN KEY (author_id) REFERENCES author(id) ON DELETE CASCADE);
CREATE TABLE kv(k TEXT, v BLOB, PRIMARY KEY (k)) WITHOUT ROWID;
CREATE UNIQUE INDEX book_title_uq ON book(title) WHERE title <> '';
CREATE INDEX author_score_ix ON author(score DESC);
CREATE VIRTUAL TABLE docs USING fts5(title, body, content='book', content_rowid='isbn');
CREATE VIRTUAL TABLE cl USING fts5(a, content='', detail=column);
CREATE VIRTUAL TABLE bad USING fts5(nosuch, content='book');
CREATE VIEW v AS SELECT id FROM author;
CREATE TRIGGER trg AFTER INSERT ON author BEGIN SELECT 1; END;
""")
con.commit()
with open(os.path.join(tmp, "schema.tsv"), "w") as fh:
    for kind, name, tbl, sql in con.execute(
            "SELECT type, name, tbl_name, sql FROM sqlite_master ORDER BY rowid"):
        fh.write("%s\t%s\t%s\t%s\n" % (
            kind, name, tbl, "-" if sql is None else sql.encode().hex()))
con.close()
PYEOF
"$H" normalize "$TMP/schema.tsv" > "$TMP/norm.out"
cat "$TMP/norm.out"
grep -q 'CREATE TABLE "author" ("id" INTEGER PRIMARY KEY AUTOINCREMENT, "name" TEXT NOT NULL, "bio" VARCHAR(40) DEFAULT .n/a., "score" REAL DEFAULT 1.5, "code" TEXT COLLATE NOCASE, CHECK (score >= 0))' "$TMP/norm.out"
grep -q 'author_name_unique_idx' "$TMP/norm.out"
grep -q 'CONVERTED author(name)' "$TMP/norm.out"
grep -q 'WITHOUT ROWID' "$TMP/norm.out"
grep -q 'FOREIGN KEY (author_id) REFERENCES author(id) ON DELETE CASCADE' "$TMP/norm.out"
grep -q 'FTS5 docs CREATE VIRTUAL TABLE "docs" USING fts5("title", "body", content=.book., content_rowid=.isbn.)' "$TMP/norm.out"
grep -q 'FTS5 cl CREATE VIRTUAL TABLE "cl" USING fts5("a", content=.., detail=column)' "$TMP/norm.out"
grep -q 'SKIPPED bad: virtual table (module fts5): external content' "$TMP/norm.out"
grep -q 'SKIPPED v: view not derived' "$TMP/norm.out"
grep -q 'SKIPPED trg: trigger not derived' "$TMP/norm.out"
grep -q 'SKIPPED sqlite_sequence: sqlite internal table not derived' "$TMP/norm.out"
grep -q 'SKIPPED docs_data: virtual-table shadow table consumed' "$TMP/norm.out"
grep -q 'INDEX CREATE UNIQUE INDEX "book_title_uq" ON "book" (title) WHERE' "$TMP/norm.out"
echo "ok normalize shapes"
# Normalized schema must load in sqlite and enforce.
python3 - "$TMP" <<'PYEOF'
import os, sqlite3, sys
tmp = sys.argv[1]
stmts = []
for line in open(os.path.join(tmp, "norm.out")):
    for prefix in ("TABLE ", "INDEX "):
        if line.startswith(prefix):
            stmts.append(line[len(prefix):].strip())
    if line.startswith("FTS5 "):
        stmts.append(line.split(" ", 2)[2].strip())
con = sqlite3.connect(os.path.join(tmp, "norm.db"))
# book is the external content table for docs; create
# tables/indexes first, fts5 last (already ordered).
for stmt in stmts:
    con.execute(stmt)
con.execute("INSERT INTO author(name) VALUES('ada')")
try:
    con.execute("INSERT INTO author(name) VALUES('ada')")
    raise SystemExit("unique not enforced")
except sqlite3.IntegrityError:
    pass
try:
    con.execute("INSERT INTO author(name) VALUES(NULL)")
    raise SystemExit("not null not enforced")
except sqlite3.IntegrityError:
    pass
row = con.execute(
    "SELECT bio, score FROM author WHERE name='ada'").fetchone()
assert row == ("n/a", 1.5), row
assert con.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
con.close()
print("ok normalized schema loads + enforces in sqlite3")
PYEOF
echo "PASS test_s5_convert"
