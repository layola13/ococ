#!/usr/bin/env python3
"""Phase 249: in-process sqlite3-module side of the duck vs sqlite
head-to-head (same synthetic dataset shape as
test/test_duck_phase249.ml: t(id TEXT PK, body TEXT, n INTEGER),
20000 rows, ~180B bodies, FTS5 on body).  Median-of-reps timings,
concurrency/BUSY semantics, kill -9 crash recovery, RSS.
Synthetic data only.  Usage: python3 bench/duck_vs_sqlite.py [dir]
"""
import os
import resource
import sqlite3
import statistics
import subprocess
import sys
import tempfile
import time

N = 20000
WORDS = ["database", "migration", "compiler", "cache", "session",
         "message", "turn", "storage", "index", "query"]


def body(i):
    return " ".join(WORDS[(i + k * 3) % 10] for k in range(24)) + f" row{i}"


def key(i):
    return f"k{i:08d}"


def bench(name, reps, fn):
    times = []
    for _ in range(reps):
        t0 = time.perf_counter()
        fn()
        times.append(time.perf_counter() - t0)
    med = statistics.median(times)
    print(f"bench249py {name} median_ms={med*1000:.3f} reps={reps} "
          f"min_ms={min(times)*1000:.3f}")
    return med


def main():
    workdir = sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp(
        prefix="duck249py-")
    os.makedirs(workdir, exist_ok=True)
    path = os.path.join(workdir, "bench.db")
    for suffix in ("", "-wal", "-shm"):
        try:
            os.remove(path + suffix)
        except OSError:
            pass
    rows = [(key(i), body(i), i) for i in range(N)]

    def build():
        c = sqlite3.connect(path)
        c.execute("PRAGMA journal_mode=WAL")
        c.execute("CREATE TABLE t(id TEXT PRIMARY KEY, body TEXT, n INTEGER)")
        c.executemany("INSERT INTO t VALUES(?,?,?)", rows)
        c.commit()
        c.execute("CREATE VIRTUAL TABLE ft USING fts5(body, id UNINDEXED)")
        c.execute("INSERT INTO ft SELECT body, id FROM t")
        c.commit()
        c.close()

    bench("sqlite bulk-insert 20000+fts+commit", 1, build)
    total = sum(os.path.getsize(path + s) for s in ("", "-wal", "-shm")
                if os.path.exists(path + s))
    print(f"bench249py sizes sqlite_total={total} sqlite_main={os.path.getsize(path)}")

    def open_point():
        c = sqlite3.connect(path)
        c.execute("SELECT n FROM t WHERE id=?", (key(9999),)).fetchone()
        c.close()

    bench("sqlite open+point", 7, open_point)
    c = sqlite3.connect(path)
    c.execute("PRAGMA journal_mode=WAL")
    keys = [key((i * 37) % N) for i in range(1000)]

    def point():
        for k in keys:
            c.execute("SELECT body, n FROM t WHERE id=?", (k,)).fetchone()

    bench("sqlite point x1000 indexed", 5, point)

    def scan():
        c.execute("SELECT count(*), sum(length(body)) FROM t").fetchone()

    bench("sqlite scan count+sum-length", 5, scan)

    def scan_rows():
        rows_ = c.execute("SELECT id, body, n FROM t").fetchall()
        assert len(rows_) == N

    bench("sqlite scan fetchall 20000", 5, scan_rows)
    upd = [key(i * 199 % N) for i in range(100)]

    def update():
        c.executemany("UPDATE t SET n=n+1 WHERE id=?", [(k,) for k in upd])
        c.commit()

    bench("sqlite update x100 + commit", 5, update)

    def delete():
        c.executemany("DELETE FROM t WHERE id=?",
                      [(key(10000 + i),) for i in range(100)])
        c.commit()

    bench("sqlite delete x100 + commit", 1, delete)

    def bulk():
        c.executemany("INSERT INTO t VALUES(?,?,?)",
                      [(f"x{i:08d}", body(i), i) for i in range(5000)])
        c.commit()
        c.execute("DELETE FROM t WHERE id LIKE 'x%'")
        c.commit()

    bench("sqlite bulk insert 5000 + commit (+cleanup)", 3, bulk)

    def fts():
        rows_ = c.execute(
            "SELECT id, bm25(ft) FROM ft WHERE ft MATCH ? "
            "ORDER BY bm25(ft) LIMIT 100",
            ('"database cache"',)).fetchall()
        assert len(rows_) == 100

    bench("sqlite fts match bm25 limit100", 7, fts)
    hits = c.execute("SELECT count(*) FROM ft WHERE ft MATCH ?",
                     ('"database cache"',)).fetchone()[0]
    print(f"bench249py fts hits sqlite={hits}")
    print(f"bench249py python-process maxrss_kib="
          f"{resource.getrusage(resource.RUSAGE_SELF).ru_maxrss}")
    c.close()

    # concurrency: 8 writer processes x 50 inserts, WAL, busy_timeout
    def writer(w):
        conn = sqlite3.connect(path, timeout=30.0)
        conn.execute("PRAGMA journal_mode=WAL")
        conn.execute("PRAGMA busy_timeout=30000")
        for i in range(50):
            conn.execute("INSERT INTO t VALUES(?,?,?)",
                         (f"c{w}-{i}", "concurrent write body", i))
            conn.commit()
        conn.close()

    sys.stdout.flush()
    t0 = time.perf_counter()
    procs = []
    for w in range(8):
        pid = os.fork()
        if pid == 0:
            try:
                writer(w)
                os._exit(0)
            except Exception as e:
                print(f"writer {w} failed: {e}", flush=True)
                os._exit(1)
        procs.append(pid)
    ok = all(os.waitpid(p, 0)[1] == 0 for p in procs)
    print(f"bench249py sqlite concurrency 8 writers x50 insert+commit "
          f"wall_ms={(time.perf_counter()-t0)*1000:.1f} ok={ok}")

    # BUSY semantics: held write lock, second writer with short timeout
    holder = sqlite3.connect(path)
    holder.execute("BEGIN IMMEDIATE")
    holder.execute("INSERT INTO t VALUES('lock-holder','x',1)")
    contender = sqlite3.connect(path, timeout=0.2)
    contender.execute("PRAGMA busy_timeout=200")
    t0 = time.perf_counter()
    try:
        contender.execute("INSERT INTO t VALUES('lock-contender','x',2)")
        contender.commit()
        busy = "no-busy"
    except sqlite3.OperationalError as e:
        busy = f"busy after {(time.perf_counter()-t0)*1000:.0f}ms: {e}"
    print(f"bench249py sqlite busy semantics: {busy}")
    holder.rollback()
    holder.close()
    contender.close()

    # crash: child commits a marker, starts a txn, parent kill -9
    crash_path = os.path.join(workdir, "crash.db")
    for suffix in ("", "-wal", "-shm"):
        try:
            os.remove(crash_path + suffix)
        except OSError:
            pass
    cc = sqlite3.connect(crash_path)
    cc.execute("PRAGMA journal_mode=WAL")
    cc.execute("CREATE TABLE t(id TEXT PRIMARY KEY, body TEXT, n INTEGER)")
    cc.executemany("INSERT INTO t VALUES(?,?,?)", rows[:2000])
    cc.commit()
    cc.close()
    child = subprocess.Popen(
        [sys.executable, "-c", f"""
import sqlite3, time
c = sqlite3.connect({crash_path!r})
c.execute("PRAGMA journal_mode=WAL")
c.execute("INSERT INTO t VALUES('crash-marker','acked before kill',1)")
c.commit()
print("acked", flush=True)
c.execute("BEGIN IMMEDIATE")
c.execute("INSERT INTO t VALUES('uncommitted','x',2)")
time.sleep(30)
"""], stdout=subprocess.PIPE, text=True)
    assert child.stdout.readline().strip() == "acked"
    time.sleep(0.3)
    child.kill()
    child.wait()
    t0 = time.perf_counter()
    rc = sqlite3.connect(crash_path)
    marker = rc.execute(
        "SELECT count(*) FROM t WHERE id='crash-marker'").fetchone()[0]
    uncommitted = rc.execute(
        "SELECT count(*) FROM t WHERE id='uncommitted'").fetchone()[0]
    integrity = rc.execute("PRAGMA integrity_check").fetchone()[0]
    print(f"bench249py sqlite crash reopen_ms="
          f"{(time.perf_counter()-t0)*1000:.3f} marker={marker} "
          f"uncommitted={uncommitted} integrity={integrity}")
    rc.close()


if __name__ == "__main__":
    main()
