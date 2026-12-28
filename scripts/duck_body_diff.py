#!/usr/bin/env python3
"""duck body differential: real opencode.db vs duck round-trip.

Counts only. This script never prints cell content, row
values, hashes of content, or query terms. The report it
emits (stdout and the optional --report JSON file) carries
table names, schema-object counts, row/cell counts, and
difference counts -- nothing else -- so the whole report
can be pasted back to the duck-db maintainers from a
machine that holds a real database.

What it does, entirely inside a fresh work directory:

  1. Hashes the source sqlite file (and its -wal/-shm
     siblings, if present) and copies them into the work
     directory. The source itself is never opened by
     sqlite or by duck; only the copy is read. The source
     is hashed again at the end and the report states
     whether it is byte-identical (it must be; a change
     means something else wrote to it during the run --
     stop opencode first, see docs/DUCK-BODY-DIFF.md).
  2. `opencode duck import-sqlite <copy> body.duck`
  3. `opencode duck export-sqlite body.duck roundtrip.db
        --schema-from <copy>`
     (conversion lives in the opencode binary; the
     standalone duck daemon binary keeps the sqlite
     converter out for RSS -- phase276)
  4. Compares the copy and the round-trip file table by
     table with python's sqlite3 (read-only URI opens):
     columns, row counts, and per-cell equality after
     row matching (primary key when the table has one,
     otherwise sorted-row pairing). Cells that differ
     only by the documented duck coercions (FLOAT stored
     as %.17g text, BLOB stored as text bytes, integral
     float vs int, int vs its decimal text) are counted
     separately as `coerced`, not as differences.
  5. FTS5/FTS4/rtree shadow tables are counted and
     excluded from cell comparison (duck rebuilds the
     virtual table, not its shadows); the virtual tables
     themselves are compared by their logical rows.
     Optionally, --fts-term TERM (repeatable, a term you
     choose from your own data) reports MATCH hit counts
     on both sides; the term itself is never echoed.

Exit codes: 0 = no differing/missing cells or rows
(coerced cells may be nonzero and are reported),
2 = differences found (see counts), 1 = the run itself
failed (copy, import, export, or compare error).

Synthetic self-test (no real database involved):

  python3 scripts/duck_body_diff.py --make-synthetic /tmp/synth.db
  python3 scripts/duck_body_diff.py --sqlite /tmp/synth.db \
      --duck-cmd "_build/default/bin/main.exe duck" \
      --workdir /tmp/body-diff-work

See docs/DUCK-BODY-DIFF.md for the full usage and safety
notes. Python 3 standard library only.
"""

import argparse
import hashlib
import json
import os
import shlex
import shutil
import sqlite3
import subprocess
import sys

SHADOW_SUFFIXES = (
    "_data", "_idx", "_content", "_docsize", "_config",  # fts5
    "_segments", "_segdir", "_stat",                     # fts4
    "_node", "_rowid", "_parent",                        # rtree
)


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def source_state(path):
    """(size, sha256) for the db and any -wal/-shm sibling."""
    state = {}
    for suffix in ("", "-wal", "-shm"):
        p = path + suffix
        if os.path.exists(p):
            state[suffix or "db"] = (os.path.getsize(p), sha256_file(p))
    return state


def quote_ident(name):
    return '"' + name.replace('"', '""') + '"'


def open_ro(path):
    uri = "file:" + path.replace("?", "%3f").replace("#", "%23") + "?mode=ro"
    con = sqlite3.connect(uri, uri=True)
    con.execute("PRAGMA query_only=ON")
    return con


def schema_objects(con):
    rows = con.execute(
        "SELECT type, name, tbl_name, sql FROM sqlite_master"
    ).fetchall()
    objects = []
    for typ, name, tbl, sql in rows:
        virtual = bool(sql) and "virtual table" in sql.lower()
        objects.append(
            {"type": typ, "name": name, "tbl_name": tbl,
             "virtual": virtual}
        )
    return objects


def table_columns(con, table):
    # (name, pk_position) in declared order
    return [(r[1], r[5]) for r in con.execute(
        "PRAGMA table_info(%s)" % quote_ident(table))]


def fetch_rows(con, table, columns):
    cols = ", ".join(quote_ident(c) for c in columns)
    return con.execute(
        "SELECT %s FROM %s" % (cols, quote_ident(table))).fetchall()


def canon(cell):
    """Canonical sort/match key; internal only, never printed."""
    if cell is None:
        return (0, "")
    if isinstance(cell, int):
        return (1, float(cell))
    if isinstance(cell, float):
        return (1, cell)
    if isinstance(cell, bytes):
        return (2, cell)
    return (2, cell.encode("utf-8", "surrogatepass"))


def cell_verdict(a, b):
    """'equal', 'coerced' (documented duck coercion), or 'diff'."""
    if type(a) is type(b) and a == b:
        return "equal"
    if a is None or b is None:
        return "diff"
    # numeric family: int / float / decimal-or-float text
    def as_float(v):
        if isinstance(v, (int, float)):
            return float(v)
        if isinstance(v, str):
            try:
                return float(v)
            except ValueError:
                return None
        return None

    fa, fb = as_float(a), as_float(b)
    if fa is not None and fb is not None:
        # %.17g round-trip of a double is exact; allow the
        # text form to parse back to the same double.
        return "coerced" if fa == fb else "diff"
    # blob vs text bytes
    def as_bytes(v):
        if isinstance(v, bytes):
            return v
        if isinstance(v, str):
            return v.encode("utf-8", "surrogatepass")
        return None

    ba, bb = as_bytes(a), as_bytes(b)
    if ba is not None and bb is not None:
        return "coerced" if ba == bb else "diff"
    return "diff"


def compare_table(src_con, dst_con, table, src_cols, dst_cols):
    result = {
        "table": table,
        "columns_src": len(src_cols),
        "columns_dst": len(dst_cols),
        "column_name_mismatches": sum(
            1 for a, b in zip(src_cols, dst_cols) if a[0] != b[0])
        + abs(len(src_cols) - len(dst_cols)),
        "rows_src": 0, "rows_dst": 0,
        "rows_missing": 0, "rows_extra": 0,
        "cells_compared": 0, "cells_equal": 0,
        "cells_coerced": 0, "cells_diff": 0,
    }
    common = min(len(src_cols), len(dst_cols))
    src_rows = fetch_rows(src_con, table, [c[0] for c in src_cols[:common]])
    dst_rows = fetch_rows(dst_con, table, [c[0] for c in dst_cols[:common]])
    result["rows_src"] = len(src_rows)
    result["rows_dst"] = len(dst_rows)

    pk_idx = [i for i, c in enumerate(src_cols[:common]) if c[1] > 0]
    pairs = []
    if pk_idx:
        dst_by_pk = {}
        for row in dst_rows:
            key = tuple(canon(row[i]) for i in pk_idx)
            dst_by_pk.setdefault(key, []).append(row)
        for row in src_rows:
            key = tuple(canon(row[i]) for i in pk_idx)
            bucket = dst_by_pk.get(key)
            if bucket:
                pairs.append((row, bucket.pop()))
            else:
                result["rows_missing"] += 1
        result["rows_extra"] = sum(len(v) for v in dst_by_pk.values())
    else:
        src_sorted = sorted(src_rows, key=lambda r: [canon(c) for c in r])
        dst_sorted = sorted(dst_rows, key=lambda r: [canon(c) for c in r])
        pairs = list(zip(src_sorted, dst_sorted))
        result["rows_missing"] = max(0, len(src_rows) - len(dst_rows))
        result["rows_extra"] = max(0, len(dst_rows) - len(src_rows))

    for a_row, b_row in pairs:
        for a, b in zip(a_row, b_row):
            result["cells_compared"] += 1
            verdict = cell_verdict(a, b)
            result["cells_" + verdict] += 1
    return result


def run_duck(duck_cmd, args):
    proc = subprocess.run(
        duck_cmd + args, capture_output=True, text=True)
    # duck import/export print counts and skipped schema
    # names only (phase276 CLI contract); pass them through.
    lines = [ln for ln in proc.stdout.splitlines() if ln.strip()]
    if proc.returncode != 0:
        # stderr may name a table/column; never cell content
        # by the same contract. Truncate defensively.
        tail = proc.stderr.strip().splitlines()[-3:]
        raise RuntimeError(
            "duck %s failed (exit %d): %s"
            % (args[0], proc.returncode, " | ".join(tail)[:300]))
    return lines


def make_synthetic(path):
    if os.path.exists(path):
        raise SystemExit("refusing to overwrite existing file: " + path)
    con = sqlite3.connect(path)
    con.execute("PRAGMA journal_mode=WAL")
    con.executescript(
        """
        CREATE TABLE session_v2 (id TEXT PRIMARY KEY, title TEXT,
          n INTEGER, score REAL, payload BLOB, note TEXT);
        CREATE INDEX idx_session_n ON session_v2(n);
        CREATE TABLE part (id INTEGER PRIMARY KEY, session_id TEXT
          REFERENCES session_v2(id), body TEXT);
        CREATE TABLE kv (k TEXT, v TEXT, PRIMARY KEY (k, v))
          WITHOUT ROWID;
        CREATE VIEW part_count AS SELECT session_id, count(*) AS c
          FROM part GROUP BY session_id;
        CREATE TRIGGER trg AFTER INSERT ON part BEGIN
          UPDATE session_v2 SET n = n + 1 WHERE id = NEW.session_id;
        END;
        """
    )
    con.executemany(
        "INSERT INTO session_v2 VALUES (?,?,?,?,?,?)",
        [("s%d" % i, "synthetic-title-%d" % i, i, i * 0.5,
          b"\x00\xffblob%d" % i, None if i % 3 else "note-%d" % i)
         for i in range(50)])
    con.executemany(
        "INSERT INTO part VALUES (?,?,?)",
        [(i, "s%d" % (i % 50), "synthetic body token%d database cache" % i)
         for i in range(200)])
    con.executemany("INSERT INTO kv VALUES (?,?)",
                    [("k%d" % i, "v%d" % i) for i in range(20)])
    try:
        con.execute(
            "CREATE VIRTUAL TABLE part_fts USING fts5(body, "
            "content='part', content_rowid='id')")
        con.execute(
            "INSERT INTO part_fts(part_fts) VALUES('rebuild')")
        fts = True
    except sqlite3.Error:
        fts = False
    con.commit()
    con.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    con.close()
    print("synthetic db written (fts5=%s): %s" % (fts, path))


def main(argv=None):
    ap = argparse.ArgumentParser(
        description="duck body differential (counts only); "
                    "see docs/DUCK-BODY-DIFF.md")
    ap.add_argument("--sqlite", help="source sqlite file "
                    "(copied, never opened in place)")
    ap.add_argument("--duck-cmd", default="opencode duck",
                    help="command prefix providing import-sqlite/"
                         "export-sqlite (default: 'opencode duck')")
    ap.add_argument("--workdir", required=False,
                    help="fresh work directory for the copy and "
                         "round-trip files (must not exist or be empty)")
    ap.add_argument("--report", help="also write the counts-only "
                    "JSON report to this path")
    ap.add_argument("--fts-term", action="append", default=[],
                    help="MATCH term to hit-count on both sides "
                         "(repeatable; the term is never echoed)")
    ap.add_argument("--make-synthetic", metavar="PATH",
                    help="write a synthetic sqlite db and exit")
    args = ap.parse_args(argv)

    if args.make_synthetic:
        make_synthetic(args.make_synthetic)
        return 0
    if not args.sqlite or not args.workdir:
        ap.error("--sqlite and --workdir are required")
    src = os.path.abspath(args.sqlite)
    workdir = os.path.abspath(args.workdir)
    if not os.path.isfile(src):
        print("error: source is not a file", file=sys.stderr)
        return 1
    if os.path.isdir(workdir) and os.listdir(workdir):
        print("error: workdir exists and is not empty", file=sys.stderr)
        return 1
    if workdir == os.path.dirname(src) or src.startswith(workdir + os.sep):
        print("error: workdir must not contain the source",
              file=sys.stderr)
        return 1
    os.makedirs(workdir, exist_ok=True)
    os.chmod(workdir, 0o700)

    report = {"tool": "duck_body_diff", "version": 1}
    try:
        before = source_state(src)
        report["source_bytes"] = before.get("db", (0, ""))[0]
        report["source_wal_bytes"] = before.get("wal", (0, ""))[0]
        copy_path = os.path.join(workdir, "src-copy.db")
        for suffix in ("", "-wal", "-shm"):
            if os.path.exists(src + suffix):
                dst = copy_path + suffix
                shutil.copyfile(src + suffix, dst)
                os.chmod(dst, 0o600)
        mid = source_state(src)
        if mid != before:
            raise RuntimeError(
                "source changed while copying; stop opencode "
                "and re-run so the copy is one generation")

        duck_path = os.path.join(workdir, "body.duck")
        roundtrip_path = os.path.join(workdir, "roundtrip.db")
        report["import_lines"] = run_duck(
            shlex.split(args.duck_cmd), ["import-sqlite", copy_path, duck_path])
        report["export_lines"] = run_duck(
            shlex.split(args.duck_cmd),
            ["export-sqlite", duck_path, roundtrip_path,
             "--schema-from", copy_path])
        report["duck_bytes"] = os.path.getsize(duck_path)
        report["roundtrip_bytes"] = os.path.getsize(roundtrip_path)

        src_con = open_ro(copy_path)
        dst_con = open_ro(roundtrip_path)
        try:
            report["integrity_src"] = src_con.execute(
                "PRAGMA integrity_check").fetchone()[0] == "ok"
            report["integrity_roundtrip"] = dst_con.execute(
                "PRAGMA integrity_check").fetchone()[0] == "ok"
            src_objs = schema_objects(src_con)
            dst_objs = schema_objects(dst_con)

            def object_counts(objs):
                counts = {}
                for o in objs:
                    counts[o["type"]] = counts.get(o["type"], 0) + 1
                return counts

            report["schema_objects_src"] = object_counts(src_objs)
            report["schema_objects_roundtrip"] = object_counts(dst_objs)
            # Names only (schema, not content). Views and
            # triggers are not carried by the export options
            # derivation today, so they surface here as a
            # known-shape count, separate from cell diffs.
            dst_names = {(o["type"], o["name"].lower())
                         for o in dst_objs}
            src_names = {(o["type"], o["name"].lower())
                         for o in src_objs}
            report["missing_schema_objects"] = sorted(
                "%s:%s" % (o["type"], o["name"]) for o in src_objs
                if (o["type"], o["name"].lower()) not in dst_names
                and not o["name"].lower().startswith("sqlite_"))
            report["extra_schema_objects"] = sorted(
                "%s:%s" % (o["type"], o["name"]) for o in dst_objs
                if (o["type"], o["name"].lower()) not in src_names
                and not o["name"].lower().startswith("sqlite_"))

            virtual = {o["name"].lower() for o in src_objs if o["virtual"]}
            src_tables = [o["name"] for o in src_objs
                          if o["type"] == "table"]
            dst_tables = {o["name"].lower(): o["name"] for o in dst_objs
                          if o["type"] == "table"}

            def is_shadow(name):
                low = name.lower()
                return any(low == v + sfx for v in virtual
                           for sfx in SHADOW_SUFFIXES)

            tables = []
            totals = {"rows_src": 0, "rows_dst": 0, "rows_missing": 0,
                      "rows_extra": 0, "cells_compared": 0,
                      "cells_equal": 0, "cells_coerced": 0,
                      "cells_diff": 0, "column_name_mismatches": 0}
            shadow_tables = 0
            internal_tables = 0
            missing_tables = []
            for name in src_tables:
                if name.lower().startswith("sqlite_"):
                    internal_tables += 1
                    continue
                if is_shadow(name):
                    shadow_tables += 1
                    continue
                dst_name = dst_tables.get(name.lower())
                if dst_name is None:
                    missing_tables.append(name)
                    continue
                entry = compare_table(
                    src_con, dst_con, name,
                    table_columns(src_con, name),
                    table_columns(dst_con, dst_name))
                tables.append(entry)
                for k in totals:
                    totals[k] += entry[k]
            extra_tables = [
                o["name"] for o in dst_objs if o["type"] == "table"
                and not o["name"].lower().startswith("sqlite_")
                and o["name"].lower() not in
                {t.lower() for t in src_tables}]
            report["tables_compared"] = len(tables)
            report["shadow_tables_skipped"] = shadow_tables
            report["internal_tables_skipped"] = internal_tables
            report["missing_tables"] = missing_tables
            report["extra_tables"] = extra_tables
            report["totals"] = totals
            report["tables"] = tables

            if args.fts_term:
                fts_counts = []
                for name in sorted(virtual):
                    for term in args.fts_term:
                        def hits(con, table):
                            try:
                                return con.execute(
                                    "SELECT count(*) FROM %s WHERE %s "
                                    "MATCH ?" % (quote_ident(table),
                                                 quote_ident(table)),
                                    (term,)).fetchone()[0]
                            except sqlite3.Error:
                                return -1
                        fts_counts.append({
                            "table": name,
                            "hits_src": hits(src_con, name),
                            "hits_roundtrip": hits(dst_con, name),
                        })
                report["fts_match_counts"] = fts_counts
        finally:
            src_con.close()
            dst_con.close()

        after = source_state(src)
        report["source_unchanged"] = (after == before)
    except (RuntimeError, sqlite3.Error, OSError) as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 1

    totals = report["totals"]
    clean = (totals["cells_diff"] == 0 and totals["rows_missing"] == 0
             and totals["rows_extra"] == 0
             and not report["missing_tables"]
             and totals["column_name_mismatches"] == 0
             and report["source_unchanged"])
    report["clean"] = clean

    print("duck body differential (counts only)")
    print("source_bytes=%d source_wal_bytes=%d duck_bytes=%d "
          "roundtrip_bytes=%d source_unchanged=%s"
          % (report["source_bytes"], report["source_wal_bytes"],
             report["duck_bytes"], report["roundtrip_bytes"],
             report["source_unchanged"]))
    for line in report["import_lines"] + report["export_lines"]:
        print(line)
    print("schema_objects_src=%s" % json.dumps(
        report["schema_objects_src"], sort_keys=True))
    print("schema_objects_roundtrip=%s" % json.dumps(
        report["schema_objects_roundtrip"], sort_keys=True))
    print("missing_schema_objects=%s extra_schema_objects=%s"
          % (",".join(report["missing_schema_objects"]) or "-",
             ",".join(report["extra_schema_objects"]) or "-"))
    print("integrity_src=%s integrity_roundtrip=%s"
          % (report["integrity_src"], report["integrity_roundtrip"]))
    print("tables_compared=%d shadow_tables_skipped=%d "
          "internal_tables_skipped=%d missing_tables=%s extra_tables=%s"
          % (report["tables_compared"], report["shadow_tables_skipped"],
             report["internal_tables_skipped"],
             ",".join(report["missing_tables"]) or "-",
             ",".join(report["extra_tables"]) or "-"))
    for t in report["tables"]:
        if (t["cells_diff"] or t["rows_missing"] or t["rows_extra"]
                or t["column_name_mismatches"] or t["cells_coerced"]):
            print("table %s rows=%d/%d missing=%d extra=%d "
                  "cells=%d equal=%d coerced=%d diff=%d col_mismatch=%d"
                  % (t["table"], t["rows_src"], t["rows_dst"],
                     t["rows_missing"], t["rows_extra"],
                     t["cells_compared"], t["cells_equal"],
                     t["cells_coerced"], t["cells_diff"],
                     t["column_name_mismatches"]))
    print("totals rows=%d/%d missing=%d extra=%d cells=%d equal=%d "
          "coerced=%d diff=%d"
          % (totals["rows_src"], totals["rows_dst"],
             totals["rows_missing"], totals["rows_extra"],
             totals["cells_compared"], totals["cells_equal"],
             totals["cells_coerced"], totals["cells_diff"]))
    for entry in report.get("fts_match_counts", []):
        print("fts %s hits_src=%d hits_roundtrip=%d"
              % (entry["table"], entry["hits_src"],
                 entry["hits_roundtrip"]))
    print("clean=%s" % clean)
    if args.report:
        with open(args.report, "w") as f:
            json.dump(report, f, indent=1, sort_keys=True)
            f.write("\n")
        os.chmod(args.report, 0o600)
    return 0 if clean else 2


if __name__ == "__main__":
    sys.exit(main())
