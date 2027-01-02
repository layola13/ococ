#!/usr/bin/env python3
# Synthetic perf bench: 20k rows, warmup2+5 median.
# Usage: bench_perf.py <duck-rattle-binary> [workdir]
#        [--disk] [--extended | --extended-only]
# Default (no flags): full duck bench below, unchanged
# corpus, op order, timing boundaries and output keys,
# so old numbers stay comparable. The only default-path
# change is the daemon stdout/stderr sink: a real log
# file in the scratch dir instead of /dev/null (broken
# on this box: a regular file that accumulates writes);
# the daemon prints nothing on the bench path, so this
# is outside every timed section's semantics.
# --extended: after the default bench and seal sections
# complete (old numbers measured first, unperturbed),
# run the extended sections below with the same
# warmup2+5 median discipline: reload breakdown
# (spawn-to-socket / connect+hello / first-op fold),
# update first-200 (incl. one-time fold) vs steady
# 200s, and FTS build/query on ten corpus shapes
# (large vocabulary, long documents, CJK, rare term,
# pure CJK, trigram, porter, big vocabulary, long
# tokens, caps), each with a same-shape sqlite FTS5
# counterpart (equivalent tokenizer config; see the
# per-shape notes at FTS_SHAPES for the CJK superset
# difference). Duck/sqlite order alternates by rep
# parity, so extended duck build medians are not
# strictly comparable to pre-sqlite-counterpart runs.
# --extended-only: skip the default bench, run only
# the extended sections. --disk cannot combine with
# either extended flag (rejected, not silently run).
# --disk: focused same-directory duck-vs-sqlite ack bench
# (update200 + conc8x50 only) so fsync cost is whatever
# the workdir filesystem really charges -- point workdir
# at a real-disk directory (default ~/workspace/duck-
# rattle-bench-disk) instead of tmpfs /tmp. sqlite runs
# WAL + synchronous=FULL, one commit per op, in-process;
# duck runs through the daemon (ack after fsync, group
# commit for conc). workdir is scratch: removed at exit.
# --hardened (batch8, opt-in): measurement-hardening
# sections only, no existing shape/default changed.
# Alone it skips the default bench (like --extended-only);
# with --extended it runs after the extended sections.
#   variance: FTS build repeatability for large_vocab /
#     long_doc / cjk / rare_term / trigram / caps --
#     round-robin interleaved reps on pristine copies of
#     one imported corpus per shape, warmup2 + --reps
#     (default 9) measured, median/mean/stdev/cv/min/max/
#     p95/MAD per shape; corpus/duck/sidecar sha256
#     distinct-counts pin input+output determinism.
#   reload: fold segmented by pre-op variant (direct /
#     ping / stats / row_get before the first row_put)
#     x state (clean import / journal500 tail), segment
#     medians + variance; journal-minus-clean median
#     delta estimates replay, first-minus-second put
#     estimates the one-time fold. Estimates, labelled.
#   idle: multi-table (t20k+a/b/c10k) Pss/Rss/VmHWM by
#     stage -- lazy fresh, per-table row_get touch,
#     fts_create+search+demote, idle waits
#     (--idle-secs, default 3,10 cumulative), re-touch
#     rebound, idle again. Table-level idle eviction
#     does not exist yet (batch7); this is the before/
#     after form that makes it measurable when it lands:
#     idle delta vs demote stage, per-table touch deltas.
#   --ab <binary2> [--ab-shape long_doc]: reproducible
#     A/B for one FTS shape (default long_doc, the
#     batch7 +3-6% shard regression): same pristine
#     corpus copy for both binaries, ABBA order per
#     pair, warmup2 pairs + --reps pairs, paired B/A
#     ratio median/geomean/win-count + per-side variance.
#     Point --ab at the same binary for the noise floor.
#   --only variance|reload|idle|ab runs one section.
#   --idle-reps N (default 3, no warmup: idle waits
#     dominate; rep0 is printed raw like the rest).
# --hardened/--ab cannot combine with --disk.
# --fold-ab=self|<binary2> (batch11 S8, opt-in):
# paired reload hello/fold A/B on pristine copies
# of the clean-import corpus, ABBA order per pair,
# warmup2 pairs + --reps pairs. =self: A is BIN
# with DUCK_RATTLE_C=0, B is BIN with the C fold
# kernels on (same-binary kernel on/off). =<path>:
# A is BIN, B is that binary, neither env-forced
# (HEAD-vs-new). Segments per run: spawn-to-socket,
# connect+hello, first row_put (one-time fold),
# second row_put; fold_est = first - second (an
# estimate, as --hardened reload). Paired B/A
# ratios for hello/first/fold_est plus per-side
# stats; a row_get content check after the puts
# guards fold equivalence on every run. Alone it
# skips the default bench; cannot combine with
# --disk/--extended/--hardened/--decomp.
# --decomp (batch10 S8, opt-in): caps/long_doc/rare
# build decomposition. One-dimension variants of the
# three 1.19-1.20x shapes (drop the unique row<i>
# term, all-lower, same tokens over 20k docs, doc
# floors, memo/C-kernel env off) interleaved
# round-robin on pristine copies, warmup2 + --reps,
# duck wall + daemon CPU (sum of thread schedstat,
# contention-resistant when sibling shards share the
# box) and same-shape sqlite wall + process CPU,
# paired ratios vs rare_term. Alone it skips the
# default bench; cannot combine with --disk.
# --seal-profile (batch16 S8, opt-in): seal/unseal
# decomposition on the default bench corpus (same
# import, same seal/unseal CLI shape as the default
# seal_unseal section, split per direction). Arms
# default / no-overlap (DUCK_RATTLE_SEAL_OVERLAP +
# UNSEAL_OVERLAP off) / gcm-ctx-off / c0
# (DUCK_RATTLE_C=0, pure-Rattle bodies) / none
# (OPENCODE_DUCK_SEALED_MODE=none: no PBKDF2, no
# GCM -- read/MD5/write floor) run round-robin
# interleaved (arm order rotates per rep, so load
# drift spreads across arms), warmup2 + --reps
# measured per arm. Each run reports wall and
# child CPU (wait4 rusage utime+stime of the
# seal/unseal process, all its threads: the
# contention-resistant pair metric when sibling
# shards share the box; wall goes bimodal under
# CPU quota). Roundtrip sha256 of the unsealed
# output is checked against the input duck on
# every run (outside the timed sections), and
# the sealed size is pinned per arm. Inherited
# OPENCODE_DUCK_SEALED_MODE / OPENCODE_DUCK_KEY /
# OPENCODE_DUCK_KEY_FILE / DUCK_RATTLE_* are
# stripped from the child env before the arm
# overrides apply, so arms mean the same thing
# in any coordinator shell; the default bench
# seal section above is untouched. Reading the
# arms: default-none estimates PBKDF2+GCM CPU,
# no-overlap-default the derive-overlap saving,
# c0-default the whole C-kernel contribution.
# Alone it skips the default bench; cannot
# combine with --disk/--extended/--hardened/
# --decomp/--fold-ab/--seal-ab.
# --mem-profile (batch17 S8, opt-in): hot/idle
# Pss decomposition of the default bench sequence
# (fresh / update200 / delete200 / restore200 /
# conc8x50 / fts_create / phrase / bm25_1 /
# bm25_x9 / idle3s / retouch_search / idle3s_2;
# delete and restore split, unlike run_once, so
# the eq-delete hidden-index build at the 3rd
# delete on a >=2048-row table is its own stage
# delta). Each stage reads /proc/<pid>/smaps and
# splits Pss by mapping class (exe-file / anon /
# other-file) with Private_Dirty/Private_Clean/
# Shared_Clean/AnonHugePages, anon mapping count
# and largest anon mappings, thread count and op
# ms: the headline pss_fts/search/idle3s numbers
# alone cannot say whether hot Pss is live rows,
# the packed form, kept-but-free allocator
# segments or resident code pages, and the idle
# floor is mostly exe-file pages, which bounds
# what app-layer idle work can still win. Arms
# run round-robin interleaved (order rotates per
# rep), --idle-reps reps (default 3, no warmup:
# idle waits dominate), pristine corpus copy per
# run, inherited demote/evict env stripped:
#   default: shipped knobs (incl. the batch17
#     write-path kept-segment release every 128
#     acked group writes).
#   wrel0: OPENCODE_DUCK_WRITE_RELEASE_EVERY=0
#     (prices that release: default-vs-wrel0 at
#     delete200/restore200/conc8x50 is its hot-Pss
#     effect; fts_create/bm25_x9 should not move,
#     the build/search re-touch segments).
#   demote1: OPENCODE_DUCK_FTS_DEMOTE_AFTER_
#     SEARCHES=1 (search-count release after the
#     first search instead of the 8th: prices the
#     search-transient kept segments at bm25_1).
#   noevict: OPENCODE_DUCK_TABLE_EVICT_IDLE_MS=0
#     (idle attribution: table eviction off, FTS
#     demote still on).
#   pause04: default knobs plus a 0.4s pause
#     after restore200, before conc -- the
#     connection idle release (250ms slice) hands
#     kept-but-free segments back, so pause04 vs
#     default at conc8x50 prices the kept segment
#     share there; whether it survives fts_create
#     (build/search re-touch segments) is read off
#     the later stages. It is a residency
#     counterfactual, not a shipped config: a
#     periodic write-path release would have to
#     earn the same drop without the pause and
#     pay its heap-scan cost on the ack path.
# Per-rep stage Pss vals are printed (update200
# is bimodal: THP/segment placement, median alone
# hides it) plus paired arm-minus-default stage
# deltas. Alone it skips the default bench;
# cannot combine with --disk/--extended/
# --hardened/--decomp/--fold-ab/--seal-profile/
# --seal-ab.
# --seal-ab=self|<binary2> (batch16 S8, opt-in):
# paired seal/unseal A/B, ABBA order per pair,
# warmup2 pairs + --reps pairs, same corpus and
# per-run roundtrip check as --seal-profile.
# =self: A is BIN default, B is BIN with
# DUCK_RATTLE_C=0 (kernel on/off). =<path>: A is
# BIN, B is that binary (HEAD-vs-new), neither
# env-forced beyond the stripped base env above.
# Paired B/A ratios for seal/unseal/sum wall and
# CPU plus per-side stats; no verdict printed.
import socket,struct,subprocess,os,time,statistics,sqlite3,shutil,sys,threading,hashlib,math,resource
BIN=sys.argv[1]
_FLAGS=("--disk","--extended","--extended-only","--hardened",
        "--decomp","--seal-profile","--mem-profile")
_VALUE_FLAGS=("--ab","--ab-shape","--reps","--idle-secs",
              "--idle-reps","--only","--fold-ab","--seal-ab")
_opts={};_rest=[];_argv=list(sys.argv[2:]);_i=0
while _i<len(_argv):
    _a=_argv[_i]
    _k,_eq,_v=_a.partition("=")
    if _k in _VALUE_FLAGS:
        if not _eq:
            _i+=1
            if _i>=len(_argv):
                print(_k,"needs a value",file=sys.stderr);sys.exit(2)
            _v=_argv[_i]
        _opts[_k[2:].replace("-","_")]=_v
    else:
        _rest.append(_a)
    _i+=1
_args=[a for a in _rest if a not in _FLAGS]
DISK="--disk" in _rest
EXTENDED_ONLY="--extended-only" in _rest
EXTENDED=EXTENDED_ONLY or "--extended" in _rest
AB_BIN=_opts.get("ab")
AB_SHAPE=_opts.get("ab_shape","long_doc")
ONLY=_opts.get("only","all")
HARDENED=("--hardened" in _rest or AB_BIN is not None
          or "only" in _opts)
DECOMP="--decomp" in _rest
FOLD_AB=_opts.get("fold_ab")
SEAL_PROFILE="--seal-profile" in _rest
SEAL_AB=_opts.get("seal_ab")
MEM_PROFILE="--mem-profile" in _rest
if ONLY not in ("all","variance","reload","idle","ab"):
    print("--only must be variance|reload|idle|ab",
          file=sys.stderr);sys.exit(2)
if ONLY=="ab" and not AB_BIN:
    print("--only ab needs --ab <binary2>",
          file=sys.stderr);sys.exit(2)
try:
    REPS=int(_opts.get("reps","9"))
    IDLE_REPS=int(_opts.get("idle_reps","3"))
    IDLE_SECS=[float(x) for x in
               _opts.get("idle_secs","3,10").split(",") if x]
except ValueError as e:
    print("bad numeric option:",e,file=sys.stderr);sys.exit(2)
if REPS<3 or IDLE_REPS<1 or not IDLE_SECS or \
        any(s<=0 for s in IDLE_SECS) or \
        IDLE_SECS!=sorted(IDLE_SECS):
    print("--reps>=3, --idle-reps>=1, --idle-secs "
          "positive ascending",file=sys.stderr);sys.exit(2)
if DISK and EXTENDED:
    print("--disk cannot combine with --extended/"
          "--extended-only",file=sys.stderr);sys.exit(2)
if DISK and HARDENED:
    print("--disk cannot combine with --hardened/--ab",
          file=sys.stderr);sys.exit(2)
if DISK and DECOMP:
    print("--disk cannot combine with --decomp",
          file=sys.stderr);sys.exit(2)
if FOLD_AB and (DISK or DECOMP or EXTENDED or HARDENED):
    print("--fold-ab cannot combine with --disk/"
          "--extended/--hardened/--decomp",
          file=sys.stderr);sys.exit(2)
if (SEAL_PROFILE or SEAL_AB) and (DISK or DECOMP
        or EXTENDED or HARDENED or FOLD_AB):
    print("--seal-profile/--seal-ab cannot combine "
          "with --disk/--extended/--hardened/"
          "--decomp/--fold-ab",file=sys.stderr)
    sys.exit(2)
if SEAL_PROFILE and SEAL_AB:
    print("--seal-profile cannot combine with "
          "--seal-ab",file=sys.stderr);sys.exit(2)
if MEM_PROFILE and (DISK or DECOMP or EXTENDED
        or HARDENED or FOLD_AB or SEAL_PROFILE
        or SEAL_AB):
    print("--mem-profile cannot combine with "
          "--disk/--extended/--hardened/--decomp/"
          "--fold-ab/--seal-profile/--seal-ab",
          file=sys.stderr);sys.exit(2)
BASE=_args[0] if _args else (os.path.expanduser(
    "~/workspace/duck-rattle-bench-disk") if DISK
    else "/tmp/duck-rattle-bench")
WORDS=["database","cache","query","index","table","row","search","engine","storage","journal"]
def corpus(path):
    if os.path.exists(path):os.remove(path)
    c=sqlite3.connect(path);c.execute("create table t(id text, body text, n integer)")
    c.executemany("insert into t values(?,?,?)",
        [(f"id{i}"," ".join(WORDS[(i+j)%10] for j in range(24))+f" row{i}",i) for i in range(20000)])
    c.commit();c.close()
def frame(fields):
    p=b"".join(struct.pack(">I",len(f))+f for f in fields)
    return struct.pack(">I",len(p))+p
class Client:
    def __init__(self,sock):
        self.s=socket.socket(socket.AF_UNIX);self.s.connect(sock);self.buf=b"";self.i=0
    def call(self,*args):
        self.i+=1
        self.s.sendall(frame([str(self.i).encode()]+[a.encode() for a in args]))
        while len(self.buf)<4:self.buf+=self.s.recv(65536)
        n=struct.unpack(">I",self.buf[:4])[0]
        while len(self.buf)<4+n:self.buf+=self.s.recv(262144)
        payload=self.buf[4:4+n];self.buf=self.buf[4+n:]
        out=[];j=0
        while j<len(payload):
            ln=struct.unpack(">I",payload[j:j+4])[0];j+=4;out.append(payload[j:j+ln]);j+=ln
        return out
def pss(pid):
    for line in open(f"/proc/{pid}/smaps_rollup"):
        if line.startswith("Pss:"):return int(line.split()[1])
    return -1
def spawn_daemon(d,duck,sock,binary=None,env=None):
    # Daemon stdout/stderr go to a real log file in the
    # scratch dir, never /dev/null (see header). Returns
    # (proc, logfile); caller kills, waits, closes.
    # env (decomp section): extra daemon env vars.
    if os.path.exists(sock):os.remove(sock)
    log=open(os.path.join(d,"daemon.log"),"ab")
    full_env=None
    if env:
        # A None value deletes the key (mem-profile
        # strips inherited demote/evict knobs).
        full_env=dict(os.environ)
        for k,v in env.items():
            if v is None:full_env.pop(k,None)
            else:full_env[k]=v
    proc=subprocess.Popen([binary or BIN,"serve",duck,sock],
        stdout=log,stderr=log,env=full_env)
    return proc,log
def stop_daemon(proc,log):
    proc.kill();proc.wait();log.close()
def run_once(tag):
    d=os.path.join(BASE,tag);shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    corpus(f"{d}/s.db")
    t0=time.perf_counter();subprocess.run([BIN,"import-sqlite",f"{d}/s.db",f"{d}/d.duck"],check=True,capture_output=True);imp=(time.perf_counter()-t0)*1000
    sock=f"{d}/d.sock"
    proc,log=spawn_daemon(d,f"{d}/d.duck",sock)
    try:
        for _ in range(200):
            if os.path.exists(sock):break
            time.sleep(0.05)
        c=Client(sock);c.call("hello","1");pss_fresh=pss(proc.pid)
        t0=time.perf_counter()
        for i in range(200):c.call("row_put","t",f"Tid{i}",f"Tupdated body {i} database cache","I"+str(i))
        upd=(time.perf_counter()-t0)*1000
        t0=time.perf_counter()
        for i in range(200):c.call("row_delete_keys","t","1","id",f"Tid{i}")
        for i in range(200):c.call("row_put","t",f"Tid{i}",f"Trestored body {i} database cache","I"+str(i))
        dele=(time.perf_counter()-t0)*1000
        # kv table so conc8x50 kv_set really acks (before
        # batch3 it errored "no such table: kv" and conc
        # measured only the serve scheduling floor; import
        # drops a leading key column, so create via serve)
        r=c.call("create_table","kv","key","value","time_created","time_updated")
        assert r[1]==b"ok",r
        def worker(k):
            cc=Client(sock);cc.call("hello","1")
            for i in range(50):cc.call("kv_set",f"k{k}-{i}",f"v{i}")
        t0=time.perf_counter();ths=[threading.Thread(target=worker,args=(k,)) for k in range(8)]
        [t.start() for t in ths];[t.join() for t in ths];conc=(time.perf_counter()-t0)*1000
        stats=c.call("commit_stats")
        t0=time.perf_counter();c.call("fts_create","ft","t","body");fts_build=(time.perf_counter()-t0)*1000
        pss_fts=pss(proc.pid)
        t0=time.perf_counter();c.call("fts_search","ft",'"database cache"',"10");phrase=(time.perf_counter()-t0)*1000
        t0=time.perf_counter();c.call("fts_bm25","ft","database","10");bm25=(time.perf_counter()-t0)*1000
        pss_search=pss(proc.pid)
        for _ in range(8):c.call("fts_bm25","ft","database","10")
        pss_demote=pss(proc.pid)
        time.sleep(3);pss_idle=pss(proc.pid)
        return dict(import_ms=imp,update200=upd,delete_restore=dele,conc8x50=conc,
            fts_build=fts_build,phrase=phrase,bm25=bm25,pss_fresh_kib=pss_fresh,
            pss_fts_kib=pss_fts,pss_search_kib=pss_search,pss_demote_kib=pss_demote,
            pss_idle3s_kib=pss_idle,stats=stats)
    finally:
        stop_daemon(proc,log);shutil.rmtree(d,ignore_errors=True)
def mount_info(path):
    best=("","","","")
    for line in open("/proc/mounts"):
        p=line.split()
        if len(p)<4:continue
        mp=p[1].replace("\\040"," ")
        if path==mp or path.startswith(mp.rstrip("/")+"/"):
            if len(mp)>=len(best[1]):best=(p[0],mp,p[2],p[3])
    return best
def fsync_probe(d):
    # Append 4KiB + fsync x100: what one durable commit's
    # fsync alone costs on this filesystem (probe only;
    # real journal/WAL frames differ in size and layout).
    p=os.path.join(d,"fsync-probe.bin");vals=[]
    fd=os.open(p,os.O_CREAT|os.O_WRONLY|os.O_TRUNC,0o644)
    try:
        os.write(fd,b"x"*4096);os.fsync(fd)
        for _ in range(100):
            t0=time.perf_counter();os.write(fd,b"y"*4096);os.fsync(fd)
            vals.append((time.perf_counter()-t0)*1000)
    finally:
        os.close(fd);os.remove(p)
    vals.sort()
    return statistics.median(vals),vals[94]
def duck_ack_once(d):
    shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    corpus(f"{d}/s.db")
    subprocess.run([BIN,"import-sqlite",f"{d}/s.db",f"{d}/d.duck"],
        check=True,capture_output=True)
    sock=f"{d}/d.sock"
    proc,log=spawn_daemon(d,f"{d}/d.duck",sock)
    try:
        for _ in range(200):
            if os.path.exists(sock):break
            time.sleep(0.05)
        c=Client(sock);c.call("hello","1")
        t0=time.perf_counter()
        for i in range(200):c.call("row_put","t",f"Tid{i}",f"Tupdated body {i} database cache","I"+str(i))
        upd=(time.perf_counter()-t0)*1000
        r=c.call("create_table","kv","key","value","time_created","time_updated")
        assert r[1]==b"ok",r
        errs=[]
        def worker(k):
            try:
                cc=Client(sock);cc.call("hello","1")
                for i in range(50):
                    r=cc.call("kv_set",f"k{k}-{i}",f"v{i}")
                    assert r[1]==b"ok",r
            except BaseException as e:errs.append(e)
        t0=time.perf_counter()
        ths=[threading.Thread(target=worker,args=(k,)) for k in range(8)]
        [t.start() for t in ths];[t.join() for t in ths]
        conc=(time.perf_counter()-t0)*1000
        assert not errs,errs
        return upd,conc,c.call("commit_stats")
    finally:
        stop_daemon(proc,log)
def sqlite_ack_once(d):
    shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    corpus(f"{d}/s.db")
    def connect():
        c=sqlite3.connect(f"{d}/s.db",timeout=30,isolation_level=None)
        c.execute("PRAGMA busy_timeout=30000")
        c.execute("PRAGMA synchronous=FULL")
        return c
    c=connect()
    jm=c.execute("PRAGMA journal_mode=WAL").fetchone()[0]
    sync=c.execute("PRAGMA synchronous").fetchone()[0]
    assert jm=="wal" and sync==2,(jm,sync)  # WAL + FULL
    t0=time.perf_counter()
    for i in range(200):
        c.execute("BEGIN IMMEDIATE")
        c.execute("INSERT OR REPLACE INTO t VALUES(?,?,?)",
            (f"Tid{i}",f"updated body {i} database cache",i))
        c.execute("COMMIT")
    upd=(time.perf_counter()-t0)*1000
    c.execute("CREATE TABLE kv(key text primary key,value text,"
              "time_created text,time_updated text)")
    c.close()
    errs=[]
    def worker(k):
        try:
            cc=connect()
            for i in range(50):
                cc.execute("BEGIN IMMEDIATE")
                cc.execute("INSERT OR REPLACE INTO kv(key,value)"
                           " VALUES(?,?)",(f"k{k}-{i}",f"v{i}"))
                cc.execute("COMMIT")
            cc.close()
        except BaseException as e:errs.append(e)
    t0=time.perf_counter()
    ths=[threading.Thread(target=worker,args=(k,)) for k in range(8)]
    [t.start() for t in ths];[t.join() for t in ths]
    conc=(time.perf_counter()-t0)*1000
    assert not errs,errs
    c=connect()
    nt=c.execute("SELECT count(*) FROM t").fetchone()[0]
    nk=c.execute("SELECT count(*) FROM kv").fetchone()[0]
    c.close()
    assert (nt,nk)==(20200,400),(nt,nk)
    return upd,conc,(jm,sync)
def disk_main():
    base=os.path.realpath(BASE)
    assert base not in ("/",os.path.expanduser("~"),
        os.path.expanduser("~/workspace")),base
    shutil.rmtree(base,ignore_errors=True);os.makedirs(base)
    try:
        src,mp,fstype,opts=mount_info(base)
        print("disk-mode base",base)
        print("mount",src,mp,fstype,opts)
        print("loadavg",[round(x,2) for x in os.getloadavg()])
        med,p95=fsync_probe(base)
        print("fsync_probe_4k_append median_ms",round(med,3),
              "p95_ms",round(p95,3))
        res=[]
        for i in range(7):  # warmup 2 + 5, order alternates
            pair={}
            order=[("duck",duck_ack_once),("sqlite",sqlite_ack_once)]
            if i%2:order.reverse()
            for name,fn in order:
                pair[name]=fn(os.path.join(base,f"r{i}-{name}"))
            res.append(pair)
            print("rep",i,"warmup" if i<2 else "",
                  "duck upd/conc",[round(x,1) for x in pair["duck"][:2]],
                  "sqlite upd/conc",[round(x,1) for x in pair["sqlite"][:2]])
        for name in ("duck","sqlite"):
            for j,k in enumerate(("update200","conc8x50")):
                vals=[r[name][j] for r in res[2:]]
                print(name,k,"median",round(statistics.median(vals),2),
                      "vals",[round(v,1) for v in vals])
        for j,k in enumerate(("update200","conc8x50")):
            dm=statistics.median([r["duck"][j] for r in res[2:]])
            sm=statistics.median([r["sqlite"][j] for r in res[2:]])
            print(k,"duck/sqlite median ratio",round(dm/sm,3))
        print("duck commit_stats",res[-1]["duck"][2])
        print("sqlite pragmas journal_mode/synchronous",
              res[-1]["sqlite"][2])
    finally:
        shutil.rmtree(base,ignore_errors=True)
# ---- extended sections (opt-in: --extended[-only]) ----
# Same synthetic-only rule and warmup2+5 median as the
# default bench. FTS query timings are single calls at
# limit 10, mirroring the default phrase/bm25 keys;
# *_hits is the returned-hit count (capped at 10), not
# total matches. Reload segments: spawn_to_socket =
# Popen to socket file appearing (process start + load
# + bind; 0.25ms poll granularity), hello = connect
# (with retry until listen) + hello call, first_op =
# first full op after hello (one row_put ack, includes
# the one-time deferred-table fold), second_op = the
# next identical-shape row_put (steady single ack).
# Update first200 is the default update200 shape on a
# pristine copy (includes the fold); steady200 and
# steady2_200 re-put the same 200 ids. *_fold_est_ms
# are differences (first minus steady), estimates of
# the one-time fold, not direct measurements.
CJK_WORDS=["数据库","缓存","查询","索引","表格","搜索","引擎",
    "存储","日志","事务","锁","恢复","备份","压缩","加密",
    "进程","内存","磁盘","网络","协议"]
PORTER_WORDS=["running","databases","caches","queries",
    "indexing","searches","storage","journals","engines",
    "tables"]
def _rare_body(i):
    b=" ".join(WORDS[(i+j)%10] for j in range(24))+f" row{i}"
    return b+(" zzrareterm database"
              if i in (7,10007,19999) else "")
def _long_token(k):
    return f"w{k%20000:05d}"+"abcdefghij"*6
def _caps_body(i):
    return " ".join(
        WORDS[(i+j)%10].upper() if j%3==0 else
        WORDS[(i+j)%10].capitalize() if j%3==1 else
        WORDS[(i+j)%10] for j in range(24))+f" row{i}"
# Tokenizer equivalence (duck spec -> sqlite tokenize=):
# duck default (no spec) is unicode61 remove_diacritics 1
# PLUS a CJK unigram/bigram layer; duck "porter" is
# porter unicode61 remove_diacritics 1 plus the same CJK
# layer (porter stems non-CJK tokens only); duck
# "trigram" is case-insensitive, remove_diacritics 0.
# sqlite gets the same named tokenizer configured
# explicitly, but has no CJK layer: on CJK text duck is
# a strict superset (unspaced CJK run = one sqlite
# token, so cjk/cjkpure sqlite queries return 0 hits
# and its token count is far lower -- build times there
# compare different token volumes, see sqlite_vocab).
# On the non-CJK shapes the token streams are equivalent
# (case fold, porter stemming, trigram windows).
# sqlite build = external-content FTS5 (content='t',
# detail=full default, positions stored like duck)
# create + 'rebuild' + commit, in-process; duck build =
# daemon fts_create ack incl. IPC and sidecar write.
# sqlite queries are in-process MATCH ... ORDER BY
# bm25(ft) LIMIT 10; duck queries are single daemon
# calls at limit 10. *_hits is returned hits (cap 10).
# name, docs, shape descriptor, body(i), phrase query,
# bm25 query, extra (label, op, query), duck tokenizer
# spec (None = default), sqlite tokenize= value,
# sqlite queries expected to return 0 hits (CJK
# superset shapes only; pinned by assert)
FTS_SHAPES=[
    ("large_vocab",20000,"24 tok/doc, vocab 5000",
     lambda i:" ".join(f"w{(i*37+j*101)%5000:04d}"
                       for j in range(24))+f" row{i}",
     '"w0000 w0101"',"w1234",("prefix","fts_search","w123*"),
     None,"unicode61 remove_diacritics 1",False),
    ("long_doc",2000,"512 tok/doc, vocab 10",
     lambda i:" ".join(WORDS[(i+j)%10]
                       for j in range(512))+f" row{i}",
     '"database cache"',"database",
     ("bm25_storage","fts_bm25","storage"),
     None,"unicode61 remove_diacritics 1",False),
    ("cjk",20000,"12 CJK words/doc unspaced + row<i>, vocab 20",
     lambda i:"".join(CJK_WORDS[(i+j)%20]
                      for j in range(12))+f" row{i}",
     '"数据库缓存"',"数据库",("term","fts_search","缓存"),
     None,"unicode61 remove_diacritics 1",True),
    ("rare_term",20000,"default shape, zzrareterm in 3 docs",
     _rare_body,'"zzrareterm database"',"zzrareterm",
     ("bm25_common","fts_bm25","database"),
     None,"unicode61 remove_diacritics 1",False),
    ("cjkpure",20000,"12 CJK words/doc unspaced, no ASCII, vocab 20",
     lambda i:"".join(CJK_WORDS[(i+j)%20]
                      for j in range(12)),
     '"数据库缓存"',"数据库",("term","fts_search","缓存"),
     None,"unicode61 remove_diacritics 1",True),
    ("trigram",20000,"default shape, trigram tokenizer",
     lambda i:" ".join(WORDS[(i+j)%10]
                       for j in range(24))+f" row{i}",
     '"database cache"',"databas",
     ("substr","fts_search","tabase"),
     "trigram","trigram case_sensitive 0 remove_diacritics 0",
     False),
    ("porter",20000,"24 inflected tok/doc, vocab 10, porter",
     lambda i:" ".join(PORTER_WORDS[(i+j)%10]
                       for j in range(24))+f" row{i}",
     '"running databases"',"run",
     ("stem","fts_search","database"),
     "porter","porter unicode61 remove_diacritics 1",False),
    ("bigvocab",20000,"24 tok/doc, vocab 100000",
     lambda i:" ".join(f"w{(i*37+j*101)%100000:05d}"
                       for j in range(24))+f" row{i}",
     '"w00000 w00101"',"w12345",("prefix","fts_search","w123*"),
     None,"unicode61 remove_diacritics 1",False),
    ("longtoken",20000,"8 tok/doc of 66 chars, vocab 20000",
     lambda i:" ".join(_long_token(i*8+j)
                       for j in range(8))+f" row{i}",
     f'"{_long_token(0)} {_long_token(1)}"',_long_token(123),
     ("prefix","fts_search","w00123abc*"),
     None,"unicode61 remove_diacritics 1",False),
    ("caps",20000,"24 tok/doc UPPER/Capitalized/lower, vocab 10",
     _caps_body,'"database cache"',"database",
     ("upper","fts_search","DATABASE"),
     None,"unicode61 remove_diacritics 1",False),
]
def shape_corpus(path,docs,body):
    if os.path.exists(path):os.remove(path)
    c=sqlite3.connect(path)
    c.execute("create table t(id text, body text, n integer)")
    c.executemany("insert into t values(?,?,?)",
        [(f"id{i}",body(i),i) for i in range(docs)])
    c.commit();c.close()
def spawn_timed(d,duck,sock,binary=None,env=None):
    t0=time.perf_counter()
    proc,log=spawn_daemon(d,duck,sock,binary=binary,env=env)
    try:
        while not os.path.exists(sock):
            if proc.poll() is not None:
                raise RuntimeError(f"daemon exited {proc.returncode}")
            if time.perf_counter()-t0>10:
                raise RuntimeError("daemon socket timeout")
            time.sleep(0.00025)
        t_sock=time.perf_counter()
        while True:
            try:
                c=Client(sock);break
            except OSError:
                if proc.poll() is not None:
                    raise RuntimeError(
                        f"daemon exited {proc.returncode}")
                if time.perf_counter()-t0>10:
                    raise RuntimeError("daemon connect timeout")
                time.sleep(0.00025)
        r=c.call("hello","1");assert r[1]==b"ok",r
        t_hello=time.perf_counter()
    except BaseException:
        stop_daemon(proc,log);raise
    return (proc,log,c,(t_sock-t0)*1000,
            (t_hello-t_sock)*1000,t0)
def timed_query(c,op,q):
    t0=time.perf_counter();r=c.call(op,"ft",q,"10")
    ms=(time.perf_counter()-t0)*1000
    assert r[1]==b"ok",(op,q,r[:4])
    hits=int(r[2]);assert hits>0,(op,q,r[:4])
    return ms,hits
def sqlite_shape(sd,sqtok,phrase_q,bm25_q,extra,zero_ok):
    # Same-shape sqlite counterpart on an untimed copy of
    # the corpus db (copy made by caller, after duck
    # import so import never sees FTS shadow tables).
    # Build timing: external-content FTS5 create +
    # rebuild + commit. Index bytes = db file growth.
    # Vocab = distinct terms via fts5vocab (untimed;
    # exposes the CJK token-volume difference).
    path=f"{sd}/sq.db";before=os.path.getsize(path)
    c=sqlite3.connect(path)
    try:
        t=time.perf_counter()
        c.execute("create virtual table ft using fts5(body,"
                  " content='t', content_rowid='rowid',"
                  f" tokenize='{sqtok}')")
        c.execute("insert into ft(ft) values('rebuild')")
        c.commit()
        build=(time.perf_counter()-t)*1000
        out={"build_ms":build}
        for label,q in (("phrase",phrase_q),("bm25",bm25_q),
                        (f"extra_{extra[0]}",extra[2])):
            t=time.perf_counter()
            rows=c.execute(
                "select rowid from ft where ft match ?"
                " order by bm25(ft) limit 10",(q,)).fetchall()
            out[f"{label}_ms"]=(time.perf_counter()-t)*1000
            out[f"{label}_hits"]=len(rows)
            if zero_ok:
                assert len(rows)==0,(label,q,rows)
            else:
                assert len(rows)>0,(label,q)
        out["index_bytes_delta"]=os.path.getsize(path)-before
        c.execute("create virtual table ftvocab"
                  " using fts5vocab(ft,'row')")
        out["vocab"]=c.execute(
            "select count(*) from ftvocab").fetchone()[0]
        return out
    finally:
        c.close()
def extended_once(tag,rep=0):
    d=os.path.join(BASE,f"ext-{tag}")
    shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    corpus(f"{d}/s.db")
    subprocess.run([BIN,"import-sqlite",f"{d}/s.db",f"{d}/d.duck"],
        check=True,capture_output=True)
    # Pristine copy for the update lifecycle, taken
    # before any daemon touches d.duck (import leaves
    # only the .duck file; no lock/sidecar yet).
    shutil.copyfile(f"{d}/d.duck",f"{d}/d2.duck")
    out={}
    proc,log,c,spawn_ms,hello_ms,t0=spawn_timed(
        d,f"{d}/d.duck",f"{d}/d.sock")
    try:
        t=time.perf_counter()
        r=c.call("row_put","t","Tid0",
                 "Tupdated body 0 database cache","I0")
        first_op=(time.perf_counter()-t)*1000
        assert r[1]==b"ok",r
        out["reload_total_ms"]=(time.perf_counter()-t0)*1000
        t=time.perf_counter()
        r=c.call("row_put","t","Tid1",
                 "Tupdated body 1 database cache","I1")
        second_op=(time.perf_counter()-t)*1000
        assert r[1]==b"ok",r
    finally:
        stop_daemon(proc,log)
    out["reload_spawn_to_socket_ms"]=spawn_ms
    out["reload_hello_ms"]=hello_ms
    out["reload_first_op_ms"]=first_op
    out["reload_second_op_ms"]=second_op
    out["reload_fold_est_ms"]=first_op-second_op
    proc,log,c,_,_,_=spawn_timed(d,f"{d}/d2.duck",f"{d}/d2.sock")
    try:
        for key,word in (("update_first200_ms","updated"),
                         ("update_steady200_ms","steady"),
                         ("update_steady2_200_ms","steady2")):
            t=time.perf_counter()
            for i in range(200):
                r=c.call("row_put","t",f"Tid{i}",
                         f"T{word} body {i} database cache",
                         "I"+str(i))
                assert r[1]==b"ok",r
            out[key]=(time.perf_counter()-t)*1000
    finally:
        stop_daemon(proc,log)
    out["update_fold_est_ms"]=(out["update_first200_ms"]
                               -out["update_steady200_ms"])
    for (name,docs,desc,body,phrase_q,bm25_q,extra,
         duck_spec,sqtok,zero_ok) in FTS_SHAPES:
        sd=os.path.join(d,name);os.makedirs(sd)
        shape_corpus(f"{sd}/s.db",docs,body)
        out[f"fts_{name}_sqlite_bytes"]=os.path.getsize(f"{sd}/s.db")
        t=time.perf_counter()
        subprocess.run([BIN,"import-sqlite",f"{sd}/s.db",
                        f"{sd}/d.duck"],
            check=True,capture_output=True)
        out[f"fts_{name}_import_ms"]=(time.perf_counter()-t)*1000
        out[f"fts_{name}_duck_bytes"]=os.path.getsize(f"{sd}/d.duck")
        # Untimed corpus copy for the sqlite counterpart.
        shutil.copyfile(f"{sd}/s.db",f"{sd}/sq.db")
        def duck_block():
            proc,log,c,_,_,_=spawn_timed(
                sd,f"{sd}/d.duck",f"{sd}/d.sock")
            try:
                args=["fts_create","ft","t","body"]
                if duck_spec:args.append(duck_spec)
                t=time.perf_counter();r=c.call(*args)
                out[f"fts_{name}_build_ms"]=(time.perf_counter()-t)*1000
                assert r[1]==b"ok",r
                out[f"fts_{name}_pss_build_kib"]=pss(proc.pid)
                ms,hits=timed_query(c,"fts_search",phrase_q)
                out[f"fts_{name}_phrase_ms"]=ms
                out[f"fts_{name}_phrase_hits"]=hits
                ms,hits=timed_query(c,"fts_bm25",bm25_q)
                out[f"fts_{name}_bm25_ms"]=ms
                out[f"fts_{name}_bm25_hits"]=hits
                label,op,q=extra
                ms,hits=timed_query(c,op,q)
                out[f"fts_{name}_extra_{label}_ms"]=ms
                out[f"fts_{name}_extra_{label}_hits"]=hits
                out[f"fts_{name}_pss_search_kib"]=pss(proc.pid)
                sidecar=f"{sd}/d.duck.ftsidx"
                assert os.path.exists(sidecar),sidecar
                out[f"fts_{name}_duck_sidecar_bytes"]=(
                    os.path.getsize(sidecar))
                if name=="rare_term":
                    assert out[f"fts_{name}_phrase_hits"]==3,out
                    assert out[f"fts_{name}_bm25_hits"]==3,out
            finally:
                stop_daemon(proc,log)
        def sqlite_block():
            sq=sqlite_shape(sd,sqtok,phrase_q,bm25_q,extra,
                            zero_ok)
            for k,v in sq.items():
                out[f"fts_{name}_sqlite_{k}"]=v
        # Alternate duck/sqlite order by rep parity (as
        # --disk does) so neither side always gets the
        # warmer cache / earlier load slot.
        blocks=[duck_block,sqlite_block]
        if rep%2:blocks.reverse()
        for block in blocks:block()
        out[f"fts_{name}_build_duck_sqlite_ratio"]=(
            out[f"fts_{name}_build_ms"]
            /out[f"fts_{name}_sqlite_build_ms"])
        # Bound scratch footprint (tmpfs): drop the shape
        # dir once measured; deletion is untimed.
        shutil.rmtree(sd,ignore_errors=True)
    shutil.rmtree(d,ignore_errors=True)
    return out
def extended_main():
    print("extended sections (opt-in) warmup2+5 median")
    print("base",BASE,"mount",mount_info(os.path.realpath(BASE)))
    print("sqlite_version",sqlite3.sqlite_version)
    print("loadavg_start",[round(x,2) for x in os.getloadavg()])
    for (name,docs,desc,body,phrase_q,bm25_q,extra,
         duck_spec,sqtok,zero_ok) in FTS_SHAPES:
        print(f"fts shape {name}: {docs} docs, {desc}; "
              f"phrase={phrase_q} bm25={bm25_q} "
              f"extra {extra[0]}: {extra[1]} {extra[2]}; "
              f"duck_tokenizer={duck_spec or 'default'} "
              f"sqlite_tokenize='{sqtok}'"
              +(" sqlite_zero_hits_expected(CJK superset)"
                if zero_ok else ""))
    res=[]
    for i in range(7):
        r=extended_once(f"r{i}",rep=i);res.append(r)
        print("ext rep",i,"warmup" if i<2 else "",
              "duck_first" if i%2==0 else "sqlite_first",
              "loadavg",[round(x,2) for x in os.getloadavg()],
              "reload spawn/hello/first",
              [round(r[k],2) for k in
               ("reload_spawn_to_socket_ms","reload_hello_ms",
                "reload_first_op_ms")],
              "upd first/steady",
              [round(r[k],1) for k in
               ("update_first200_ms","update_steady200_ms")],
              "fts duck builds",
              [round(r[f"fts_{s[0]}_build_ms"],1)
               for s in FTS_SHAPES],
              "fts sqlite builds",
              [round(r[f"fts_{s[0]}_sqlite_build_ms"],1)
               for s in FTS_SHAPES])
    for k in res[0]:
        vals=[r[k] for r in res[2:]]
        print(k,"median",round(statistics.median(vals),3),
              "vals",[round(v,2) for v in vals])
    print("fts build comparison (median of 5, duck/sqlite):")
    for s in FTS_SHAPES:
        name=s[0]
        med=lambda k:statistics.median(
            [r[f"fts_{name}_{k}"] for r in res[2:]])
        print(f"  {name}: duck {med('build_ms'):.1f}ms"
              f" sqlite {med('sqlite_build_ms'):.1f}ms"
              f" ratio {med('build_duck_sqlite_ratio'):.3f}"
              f" sidecar {med('duck_sidecar_bytes'):.0f}B"
              f" sqlite_index_delta"
              f" {med('sqlite_index_bytes_delta'):.0f}B"
              f" sqlite_vocab {med('sqlite_vocab'):.0f}")
    print("loadavg_end",[round(x,2) for x in os.getloadavg()])
# ---- hardened sections (opt-in: --hardened/--ab) ----
# See header. All inputs synthetic and deterministic;
# every build/reload rep starts from a pristine copy of
# one imported corpus, so reps differ only by machine
# state, never by input. Daemon output goes to the real
# daemon.log in the scratch dir (spawn_daemon), never
# /dev/null (broken regular file on this box).
def sha256_file(path):
    h=hashlib.sha256()
    with open(path,"rb") as f:
        for chunk in iter(lambda:f.read(262144),b""):
            h.update(chunk)
    return h.hexdigest()
def vstats(vals):
    vals=sorted(vals);n=len(vals)
    med=statistics.median(vals);mean=statistics.fmean(vals)
    sd=statistics.stdev(vals) if n>1 else 0.0
    mad=statistics.median([abs(v-med) for v in vals])
    # nearest-rank p95 (n small; labelled as such)
    p95=vals[min(n-1,math.ceil(0.95*n)-1)]
    return dict(n=n,median=med,mean=mean,stdev=sd,
                cv_pct=(100.0*sd/mean if mean else 0.0),
                min=vals[0],max=vals[-1],p95=p95,mad=mad)
def print_vstats(label,vals,unit="ms"):
    st=vstats(vals)
    print(f"{label}: n={st['n']} median={st['median']:.3f}{unit} "
          f"mean={st['mean']:.3f} stdev={st['stdev']:.3f} "
          f"cv={st['cv_pct']:.2f}% min={st['min']:.3f} "
          f"max={st['max']:.3f} p95nr={st['p95']:.3f} "
          f"mad={st['mad']:.3f} "
          f"vals={[round(v,2) for v in vals]}")
    return st
def shape_by_name(name):
    for s in FTS_SHAPES:
        if s[0]==name:return s
    print("unknown shape",name,"known",
          [s[0] for s in FTS_SHAPES],file=sys.stderr)
    sys.exit(2)
def prepare_shape(d,shape):
    # One corpus + one import per shape; reps copy the
    # pristine .duck (no sidecar/lock yet). Returns
    # (pristine_path, corpus_sha, duck_sha).
    name,docs,desc,body=shape[0],shape[1],shape[2],shape[3]
    sd=os.path.join(d,name);os.makedirs(sd)
    shape_corpus(f"{sd}/s.db",docs,body)
    subprocess.run([BIN,"import-sqlite",f"{sd}/s.db",
                    f"{sd}/pristine.duck"],
        check=True,capture_output=True)
    return sd,f"{sd}/pristine.duck",sha256_file(f"{sd}/s.db"),\
        sha256_file(f"{sd}/pristine.duck")
def fts_build_once(sd,pristine,shape,binary=None):
    # Fresh copy + fresh daemon + one fts_create (the
    # extended build timing boundary: daemon ack incl.
    # IPC + sidecar write), then phrase/bm25 singles.
    name=shape[0];phrase_q,bm25_q=shape[4],shape[5]
    duck_spec=shape[7]
    duck=f"{sd}/work.duck";sock=f"{sd}/work.sock"
    for suffix in ("",".ftsidx",".serve.lock"):
        if os.path.exists(duck+suffix):os.remove(duck+suffix)
    shutil.copyfile(pristine,duck)
    proc,log,c,spawn_ms,hello_ms,_=spawn_timed(
        sd,duck,sock,binary=binary)
    try:
        args=["fts_create","ft","t","body"]
        if duck_spec:args.append(duck_spec)
        t=time.perf_counter();r=c.call(*args)
        build=(time.perf_counter()-t)*1000
        assert r[1]==b"ok",(name,r[:4])
        pss_build=pss(proc.pid)
        phrase_ms,phrase_hits=timed_query(c,"fts_search",phrase_q)
        bm25_ms,bm25_hits=timed_query(c,"fts_bm25",bm25_q)
    finally:
        stop_daemon(proc,log)
    sidecar=duck+".ftsidx"
    assert os.path.exists(sidecar),sidecar
    return dict(build_ms=build,phrase_ms=phrase_ms,
                bm25_ms=bm25_ms,phrase_hits=phrase_hits,
                bm25_hits=bm25_hits,pss_build_kib=pss_build,
                spawn_ms=spawn_ms,hello_ms=hello_ms,
                sidecar_bytes=os.path.getsize(sidecar),
                sidecar_sha=sha256_file(sidecar))
VARIANCE_SHAPES=("large_vocab","long_doc","cjk",
                 "rare_term","trigram","caps")
def variance_main():
    print("hardened variance: warmup2 +",REPS,
          "measured, round-robin interleaved, "
          "pristine copy per rep")
    print("base",BASE,"mount",
          mount_info(os.path.realpath(BASE)))
    print("loadavg_start",[round(x,2) for x in os.getloadavg()])
    d=os.path.join(BASE,"hard-variance")
    shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    try:
        prep={}
        for name in VARIANCE_SHAPES:
            shape=shape_by_name(name)
            sd,pristine,csha,dsha=prepare_shape(d,shape)
            prep[name]=(shape,sd,pristine)
            print(f"shape {name}: {shape[1]} docs, {shape[2]}; "
                  f"corpus_sha={csha[:16]} duck_sha={dsha[:16]} "
                  f"duck_bytes={os.path.getsize(pristine)}")
        rows={name:[] for name in VARIANCE_SHAPES}
        for rep in range(2+REPS):
            # rotate start shape per rep so no shape always
            # gets the same slot in the round
            order=[VARIANCE_SHAPES[(rep+k)%len(VARIANCE_SHAPES)]
                   for k in range(len(VARIANCE_SHAPES))]
            for name in order:
                shape,sd,pristine=prep[name]
                rows[name].append(
                    fts_build_once(sd,pristine,shape))
            print("var rep",rep,"warmup" if rep<2 else "",
                  "order",order,"builds",
                  {n:round(rows[n][-1]["build_ms"],1)
                   for n in order},
                  "loadavg",
                  [round(x,2) for x in os.getloadavg()])
        for name in VARIANCE_SHAPES:
            meas=rows[name][2:]
            print_vstats(f"variance {name} build",
                         [r["build_ms"] for r in meas])
            print_vstats(f"variance {name} phrase",
                         [r["phrase_ms"] for r in meas])
            print_vstats(f"variance {name} bm25",
                         [r["bm25_ms"] for r in meas])
            print(f"variance {name} determinism: "
                  f"sidecar_bytes={sorted(set(r['sidecar_bytes'] for r in rows[name]))} "
                  f"sidecar_sha_distinct="
                  f"{len(set(r['sidecar_sha'] for r in rows[name]))}/"
                  f"{len(rows[name])} "
                  f"phrase_hits={sorted(set(r['phrase_hits'] for r in rows[name]))} "
                  f"bm25_hits={sorted(set(r['bm25_hits'] for r in rows[name]))} "
                  f"pss_build_kib_median="
                  f"{statistics.median([r['pss_build_kib'] for r in meas]):.0f}")
    finally:
        shutil.rmtree(d,ignore_errors=True)
    print("loadavg_end",[round(x,2) for x in os.getloadavg()])
def ab_main():
    shape=shape_by_name(AB_SHAPE)
    print("hardened ab: shape",AB_SHAPE,shape[1],"docs,",
          shape[2],"; warmup2 pairs +",REPS,
          "pairs, ABBA order, same pristine corpus")
    print("A",BIN,"sha",sha256_file(BIN)[:16],
          os.path.getsize(BIN))
    print("B",AB_BIN,"sha",sha256_file(AB_BIN)[:16],
          os.path.getsize(AB_BIN))
    if sha256_file(BIN)==sha256_file(AB_BIN):
        print("ab note: A and B identical -- this run is "
              "the noise floor, not a regression test")
    print("loadavg_start",[round(x,2) for x in os.getloadavg()])
    d=os.path.join(BASE,"hard-ab")
    shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    try:
        sd,pristine,csha,dsha=prepare_shape(d,shape)
        print(f"corpus_sha={csha[:16]} duck_sha={dsha[:16]} "
              f"duck_bytes={os.path.getsize(pristine)}")
        pairs=[]
        for rep in range(2+REPS):
            order=[("A",BIN),("B",AB_BIN)]
            if rep%2:order.reverse()  # ABBA across pairs
            got={}
            for tag,binary in order:
                got[tag]=fts_build_once(sd,pristine,shape,
                                        binary=binary)
            pairs.append(got)
            print("ab pair",rep,"warmup" if rep<2 else "",
                  "order","".join(t for t,_ in order),
                  "A build",round(got["A"]["build_ms"],2),
                  "B build",round(got["B"]["build_ms"],2),
                  "B/A",round(got["B"]["build_ms"]/
                              got["A"]["build_ms"],4),
                  "loadavg",
                  [round(x,2) for x in os.getloadavg()])
        meas=pairs[2:]
        for tag in ("A","B"):
            print_vstats(f"ab {tag} build",
                         [p[tag]["build_ms"] for p in meas])
            print_vstats(f"ab {tag} phrase",
                         [p[tag]["phrase_ms"] for p in meas])
        ratios=[p["B"]["build_ms"]/p["A"]["build_ms"]
                for p in meas]
        st=print_vstats("ab paired B/A build ratio",ratios,
                        unit="")
        geo=math.exp(statistics.fmean(
            [math.log(r) for r in ratios]))
        # trimmed geomean drops the extreme pair each
        # side: one contention-hit pair otherwise moves
        # the plain geomean more than a 3-6% effect
        trim=sorted(ratios)[1:-1] if len(ratios)>=5 else ratios
        tgeo=math.exp(statistics.fmean(
            [math.log(r) for r in trim]))
        wins=sum(1 for r in ratios if r<1.0)
        print(f"ab verdict inputs: median_ratio="
              f"{st['median']:.4f} geomean_ratio={geo:.4f} "
              f"trimmed_geomean_ratio={tgeo:.4f} "
              f"B_faster_pairs={wins}/{len(ratios)} "
              f"sidecar_sha_distinct_A="
              f"{len(set(p['A']['sidecar_sha'] for p in pairs))} "
              f"B={len(set(p['B']['sidecar_sha'] for p in pairs))} "
              f"sidecar_bytes_A="
              f"{sorted(set(p['A']['sidecar_bytes'] for p in pairs))} "
              f"B={sorted(set(p['B']['sidecar_bytes'] for p in pairs))}")
        print("ab reading: a +3-6% regression claim needs "
              "median/geomean ratio >1.03 with B_faster "
              "pairs near 0 and cv well under the effect; "
              "inside the same-binary noise floor it is "
              "not located. No verdict printed by design.")
    finally:
        shutil.rmtree(d,ignore_errors=True)
    print("loadavg_end",[round(x,2) for x in os.getloadavg()])
RELOAD_VARIANTS=("direct","ping","stats","rowget")
def reload_once(d,pristine,variant):
    duck=f"{d}/work.duck";sock=f"{d}/work.sock"
    for suffix in ("",".ftsidx",".serve.lock"):
        if os.path.exists(duck+suffix):os.remove(duck+suffix)
    shutil.copyfile(pristine,duck)
    proc,log,c,spawn_ms,hello_ms,t0=spawn_timed(d,duck,sock)
    try:
        pre_ms=0.0
        if variant!="direct":
            op={"ping":("ping",),"stats":("stats",),
                "rowget":("row_get","t","1","id","Tid0")
                }[variant]
            t=time.perf_counter();r=c.call(*op)
            pre_ms=(time.perf_counter()-t)*1000
            assert r[1]==b"ok",(variant,r[:4])
        t=time.perf_counter()
        r=c.call("row_put","t","Tid0",
                 "Tupdated body 0 database cache","I0")
        first_ms=(time.perf_counter()-t)*1000
        assert r[1]==b"ok",r
        t=time.perf_counter()
        r=c.call("row_put","t","Tid1",
                 "Tupdated body 1 database cache","I1")
        second_ms=(time.perf_counter()-t)*1000
        assert r[1]==b"ok",r
        total_ms=(time.perf_counter()-t0)*1000
    finally:
        stop_daemon(proc,log)
    return dict(spawn_ms=spawn_ms,hello_ms=hello_ms,
                pre_ms=pre_ms,first_put_ms=first_ms,
                second_put_ms=second_ms,
                pre_plus_first_ms=pre_ms+first_ms,
                fold_est_ms=first_ms-second_ms,
                total_ms=total_ms)
def reload_main():
    print("hardened reload: warmup2 +",REPS,
          "measured per state x variant, order rotated; "
          "segments spawn/hello/pre/first_put/second_put")
    print("loadavg_start",[round(x,2) for x in os.getloadavg()])
    d=os.path.join(BASE,"hard-reload")
    shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    try:
        corpus(f"{d}/s.db")
        subprocess.run([BIN,"import-sqlite",f"{d}/s.db",
                        f"{d}/clean.duck"],
            check=True,capture_output=True)
        # journal500 state: 500 acked puts, then kill;
        # the journal tail lives in the .duck file, so a
        # file copy is the pristine journal-state input.
        shutil.copyfile(f"{d}/clean.duck",f"{d}/jwork.duck")
        proc,log,c,_,_,_=spawn_timed(d,f"{d}/jwork.duck",
                                     f"{d}/j.sock")
        try:
            for i in range(500):
                r=c.call("row_put","t",f"Tid{i}",
                         f"Tjournal body {i} database cache",
                         "I"+str(i))
                assert r[1]==b"ok",r
        finally:
            stop_daemon(proc,log)
        shutil.copyfile(f"{d}/jwork.duck",f"{d}/journal.duck")
        states=(("clean",f"{d}/clean.duck"),
                ("journal500",f"{d}/journal.duck"))
        for name,path in states:
            print(f"reload state {name}: bytes="
                  f"{os.path.getsize(path)} sha="
                  f"{sha256_file(path)[:16]}")
        rows={(s,v):[] for s,_ in states
              for v in RELOAD_VARIANTS}
        for rep in range(2+REPS):
            combos=[(s,p,v) for s,p in states
                    for v in RELOAD_VARIANTS]
            rot=rep%len(combos)
            combos=combos[rot:]+combos[:rot]
            if rep%2:combos.reverse()
            for sname,path,variant in combos:
                rows[(sname,variant)].append(
                    reload_once(d,path,variant))
            print("reload rep",rep,"warmup" if rep<2 else "",
                  "clean/direct first",
                  round(rows[("clean","direct")][-1]
                        ["first_put_ms"],2),
                  "journal/direct first",
                  round(rows[("journal500","direct")][-1]
                        ["first_put_ms"],2),
                  "loadavg",
                  [round(x,2) for x in os.getloadavg()])
        med={}
        for sname,_ in states:
            for variant in RELOAD_VARIANTS:
                meas=rows[(sname,variant)][2:]
                for seg in ("spawn_ms","hello_ms","pre_ms",
                            "first_put_ms","second_put_ms",
                            "pre_plus_first_ms","fold_est_ms",
                            "total_ms"):
                    st=print_vstats(
                        f"reload {sname}/{variant} {seg}",
                        [r[seg] for r in meas])
                    med[(sname,variant,seg)]=st["median"]
        for variant in RELOAD_VARIANTS:
            print(f"reload replay_est[{variant}] = "
                  f"journal-clean median first_put "
                  f"{med[('journal500',variant,'first_put_ms')]-med[('clean',variant,'first_put_ms')]:.3f}ms, "
                  f"pre_plus_first "
                  f"{med[('journal500',variant,'pre_plus_first_ms')]-med[('clean',variant,'pre_plus_first_ms')]:.3f}ms, "
                  f"total "
                  f"{med[('journal500',variant,'total_ms')]-med[('clean',variant,'total_ms')]:.3f}ms "
                  f"(estimates: median differences, "
                  f"not direct segment timers)")
    finally:
        shutil.rmtree(d,ignore_errors=True)
    print("loadavg_end",[round(x,2) for x in os.getloadavg()])
def proc_mem(pid):
    out={"pss_kib":pss(pid)}
    for line in open(f"/proc/{pid}/status"):
        for key in ("VmRSS:","VmHWM:"):
            if line.startswith(key):
                out[key[:-1].lower()+"_kib"]=int(line.split()[1])
    return out
def idle_once(d,pristine):
    duck=f"{d}/work.duck";sock=f"{d}/work.sock"
    for suffix in ("",".ftsidx",".serve.lock"):
        if os.path.exists(duck+suffix):os.remove(duck+suffix)
    shutil.copyfile(pristine,duck)
    stages=[]
    proc,log,c,spawn_ms,hello_ms,_=spawn_timed(d,duck,sock)
    def stage(name,op_ms=None):
        m=proc_mem(proc.pid);m["stage"]=name
        m["op_ms"]=op_ms;stages.append(m)
        print(" idle stage",name,"pss_kib",m["pss_kib"],
              "rss_kib",m.get("vmrss_kib"),
              "hwm_kib",m.get("vmhwm_kib"),
              "op_ms",None if op_ms is None
              else round(op_ms,2))
    try:
        stage("fresh_lazy")
        for tbl in ("t","a","b","c"):
            t=time.perf_counter()
            r=c.call("row_get",tbl,"1","id","Tid0")
            ms=(time.perf_counter()-t)*1000
            assert r[1]==b"ok",(tbl,r[:4])
            stage(f"rowget_{tbl}",ms)
        t=time.perf_counter();r=c.call("fts_create","ft","t","body")
        ms=(time.perf_counter()-t)*1000
        assert r[1]==b"ok",r
        stage("fts_create_t",ms)
        ms,_=timed_query(c,"fts_bm25","database")
        stage("search1",ms)
        t=time.perf_counter()
        for _ in range(9):timed_query(c,"fts_bm25","database")
        stage("search_x10_demote",
              (time.perf_counter()-t)*1000)
        waited=0.0
        for target in IDLE_SECS:
            time.sleep(target-waited);waited=target
            stage(f"idle_{target:g}s")
        t=time.perf_counter()
        r=c.call("row_get","a","1","id","Tid0")
        ms=(time.perf_counter()-t)*1000
        assert r[1]==b"ok",r
        stage("retouch_rowget_a",ms)
        t=time.perf_counter()
        r=c.call("row_put","t","Tid0",
                 "Tretouch body database cache","I0")
        ms=(time.perf_counter()-t)*1000
        assert r[1]==b"ok",r
        stage("retouch_put_t",ms)
        time.sleep(IDLE_SECS[-1])
        stage(f"idle_final_{IDLE_SECS[-1]:g}s")
    finally:
        stop_daemon(proc,log)
    return stages
def idle_main():
    print("hardened idle: multi-table t20k+a/b/c10k,",
          IDLE_REPS,"reps (no warmup), idle_secs",
          IDLE_SECS,"cumulative; Pss stage deltas are "
          "the table-eviction before/after form")
    print("loadavg_start",[round(x,2) for x in os.getloadavg()])
    d=os.path.join(BASE,"hard-idle")
    shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    try:
        c=sqlite3.connect(f"{d}/s.db")
        for tbl,n in (("t",20000),("a",10000),
                      ("b",10000),("c",10000)):
            c.execute(f"create table {tbl}"
                      "(id text, body text, n integer)")
            c.executemany(
                f"insert into {tbl} values(?,?,?)",
                [(f"id{i}"," ".join(
                    WORDS[(i+j)%10] for j in range(24))
                  +f" row{i}",i) for i in range(n)])
        c.commit();c.close()
        subprocess.run([BIN,"import-sqlite",f"{d}/s.db",
                        f"{d}/pristine.duck"],
            check=True,capture_output=True)
        print("idle corpus duck_bytes",
              os.path.getsize(f"{d}/pristine.duck"),
              "sha",sha256_file(f"{d}/pristine.duck")[:16])
        all_stages=[]
        for rep in range(IDLE_REPS):
            print("idle rep",rep)
            all_stages.append(
                idle_once(d,f"{d}/pristine.duck"))
        names=[s["stage"] for s in all_stages[0]]
        med={}
        for idx,name in enumerate(names):
            vals=[rep[idx]["pss_kib"] for rep in all_stages]
            med[name]=statistics.median(vals)
            prev=med[names[idx-1]] if idx else med[name]
            print(f"idle pss {name}: median_kib="
                  f"{med[name]:.0f} vals={vals} "
                  f"delta_prev_kib={med[name]-prev:+.0f} "
                  f"delta_fresh_kib="
                  f"{med[name]-med['fresh_lazy']:+.0f}")
        last_idle=f"idle_{IDLE_SECS[-1]:g}s"
        print(f"idle eviction reading: "
              f"{last_idle}-search_x10_demote = "
              f"{med[last_idle]-med['search_x10_demote']:+.0f}KiB, "
              f"idle_final-retouch_put_t = "
              f"{med[f'idle_final_{IDLE_SECS[-1]:g}s']-med['retouch_put_t']:+.0f}KiB, "
              f"retouch_rowget_a-{last_idle} = "
              f"{med['retouch_rowget_a']-med[last_idle]:+.0f}KiB "
              f"(near-zero idle deltas = no table-level "
              f"eviction yet, the batch7 bound; a future "
              f"eviction must show here and rebound on "
              f"retouch)")
    finally:
        shutil.rmtree(d,ignore_errors=True)
    print("loadavg_end",[round(x,2) for x in os.getloadavg()])
def hardened_main():
    print("hardened sections (opt-in) only=",ONLY,
          "reps=",REPS,"idle_reps=",IDLE_REPS,
          "idle_secs=",IDLE_SECS)
    print("base",BASE,"mount",
          mount_info(os.path.realpath(BASE)))
    if ONLY in ("all","variance"):variance_main()
    if ONLY in ("all","ab") and AB_BIN:ab_main()
    if ONLY in ("all","reload"):reload_main()
    if ONLY in ("all","idle"):idle_main()
# ---- decomp sections (opt-in: --decomp) ----
# Batch10 S8 decomposition of the caps/long_doc/rare
# 1.19-1.20x build gap. The three shapes are pure
# ASCII, so the build never reaches tokenizer.rt:
# fts.rt's inline SWAR scan sinks through the
# fresh-build memo (batch9 S3). Each variant below
# moves one dimension off a base shape so the next
# fts-side change can be priced before it lands:
#   *_norow: drop the unique row<i> term (distinct
#     20010 -> 10 at 20k docs; posting-entry and
#     sidecar-directory cost of the unique stream)
#   lower_norow vs caps_norow: case-fold cost alone
#   long_20kx51: long_doc's ~1.03M tokens spread
#     over 20k docs (per-doc + unique-term cost)
#   floor_*: per-doc fixed cost + sidecar floor
#   *_memooff / *_coff: memo grouping and C-kernel
#     contribution (coff must be ~1.0 on ASCII
#     shapes: the C column scan is not on this path)
# Duck CPU is the daemon's summed thread schedstat
# around the fts_create ack; sqlite CPU is process
# time around create+rebuild+commit. CPU survives
# sibling-shard contention that ruins wall medians;
# both are printed, paired ratios use CPU.
def _decomp_lower(i,ntok=24,row=True):
    return " ".join(WORDS[(i+j)%10]
                    for j in range(ntok))+\
        (f" row{i}" if row else "")
def _decomp_caps_norow(i):
    return " ".join(
        WORDS[(i+j)%10].upper() if j%3==0 else
        WORDS[(i+j)%10].capitalize() if j%3==1 else
        WORDS[(i+j)%10] for j in range(24))
# name, docs, body, daemon env, sqlite counterpart
DECOMP_VARIANTS=[
    ("caps",20000,_caps_body,None,True),
    ("caps_memooff",20000,_caps_body,
     {"OPENCODE_DUCK_FTS_BUILD_MEMO":"off"},False),
    ("caps_coff",20000,_caps_body,
     {"DUCK_RATTLE_C":"0"},False),
    ("rare_term",20000,_rare_body,None,True),
    ("rare_memooff",20000,_rare_body,
     {"OPENCODE_DUCK_FTS_BUILD_MEMO":"off"},False),
    ("caps_norow",20000,_decomp_caps_norow,None,True),
    ("lower_norow",20000,
     lambda i:_decomp_lower(i,row=False),None,False),
    ("long_doc",2000,lambda i:_decomp_lower(i,512),
     None,True),
    ("long_memooff",2000,lambda i:_decomp_lower(i,512),
     {"OPENCODE_DUCK_FTS_BUILD_MEMO":"off"},False),
    ("long_coff",2000,lambda i:_decomp_lower(i,512),
     {"DUCK_RATTLE_C":"0"},False),
    ("long_norow",2000,
     lambda i:_decomp_lower(i,512,row=False),None,False),
    ("long_20kx51",20000,lambda i:_decomp_lower(i,51),
     None,True),
    ("floor_20kx1",20000,lambda i:"database",None,True),
    ("floor_20k_empty",20000,lambda i:"",None,False),
]
def _daemon_cpu_ms(pid):
    tot=0
    try:tids=os.listdir(f"/proc/{pid}/task")
    except OSError:return 0.0
    for tid in tids:
        try:
            tot+=int(open(f"/proc/{pid}/task/{tid}"
                          "/schedstat").read().split()[0])
        except Exception:pass
    return tot/1e6
def _decomp_stats(docs,body):
    toks=byt=per_doc=0;distinct=set()
    for i in range(docs):
        b=body(i);byt+=len(b)
        ts=b.lower().split();toks+=len(ts)
        distinct.update(ts);per_doc+=len(set(ts))
    return (f"docs={docs} tokens={toks} bytes={byt} "
            f"distinct={len(distinct)} "
            f"distinct_per_doc={per_doc/docs:.2f}")
def _decomp_duck_once(sd,pristine,env):
    duck=f"{sd}/work.duck";sock=f"{sd}/work.sock"
    for suffix in ("",".ftsidx",".serve.lock"):
        if os.path.exists(duck+suffix):
            os.remove(duck+suffix)
    shutil.copyfile(pristine,duck)
    proc,log,c,_,_,_=spawn_timed(sd,duck,sock,env=env)
    try:
        cpu0=_daemon_cpu_ms(proc.pid)
        t=time.perf_counter()
        r=c.call("fts_create","ft","t","body")
        wall=(time.perf_counter()-t)*1000
        cpu=_daemon_cpu_ms(proc.pid)-cpu0
        assert r[1]==b"ok",r[:4]
    finally:
        stop_daemon(proc,log)
    return wall,cpu,os.path.getsize(duck+".ftsidx")
def _decomp_sqlite_once(sd):
    path=f"{sd}/sq.db"
    shutil.copyfile(f"{sd}/s.db",path)
    before=os.path.getsize(path)
    c=sqlite3.connect(path)
    try:
        t=time.perf_counter();cpu0=time.process_time()
        c.execute("create virtual table ft using fts5("
                  "body, content='t',"
                  " content_rowid='rowid',"
                  " tokenize='unicode61"
                  " remove_diacritics 1')")
        c.execute("insert into ft(ft) values('rebuild')")
        c.commit()
        wall=(time.perf_counter()-t)*1000
        cpu=(time.process_time()-cpu0)*1000
        delta=os.path.getsize(path)-before
        c.execute("create virtual table ftvocab using"
                  " fts5vocab(ft,'row')")
        vocab=c.execute("select count(*) from"
                        " ftvocab").fetchone()[0]
        return wall,cpu,delta,vocab
    finally:
        c.close()
def decomp_main():
    print("decomp sections (opt-in) warmup2 +",REPS,
          "measured, round-robin interleaved,",
          "pristine copy per rep")
    print("base",BASE,"mount",
          mount_info(os.path.realpath(BASE)))
    print("loadavg_start",
          [round(x,2) for x in os.getloadavg()])
    d=os.path.join(BASE,"decomp")
    shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    try:
        prep={}
        for name,docs,body,env,sq in DECOMP_VARIANTS:
            sd=os.path.join(d,name);os.makedirs(sd)
            shape_corpus(f"{sd}/s.db",docs,body)
            subprocess.run([BIN,"import-sqlite",
                            f"{sd}/s.db",
                            f"{sd}/pristine.duck"],
                check=True,capture_output=True)
            prep[name]=(sd,f"{sd}/pristine.duck")
            print(f"decomp shape {name}: "
                  f"{_decomp_stats(docs,body)} "
                  f"duck_bytes="
                  f"{os.path.getsize(prep[name][1])}"
                  +(f" env={env}" if env else ""))
        duck={v[0]:[] for v in DECOMP_VARIANTS}
        sqv={v[0]:[] for v in DECOMP_VARIANTS}
        side={}
        for rep in range(2+REPS):
            order=[DECOMP_VARIANTS[(rep+k)
                     %len(DECOMP_VARIANTS)]
                   for k in range(len(DECOMP_VARIANTS))]
            if rep%2:order.reverse()
            for name,docs,body,env,sq in order:
                sd,pristine=prep[name]
                wall,cpu,sz=_decomp_duck_once(
                    sd,pristine,env)
                side[name]=sz
                if rep>=2:duck[name].append((wall,cpu))
                if sq:
                    sw,sc,delta,vocab=\
                        _decomp_sqlite_once(sd)
                    side[name+"|sqlite"]=(delta,vocab)
                    if rep>=2:sqv[name].append((sw,sc))
            print("decomp rep",rep,
                  "warmup" if rep<2 else "",
                  "loadavg",
                  [round(x,2) for x in os.getloadavg()])
        ref=[c for _,c in duck["rare_term"]]
        for name,docs,body,env,sq in DECOMP_VARIANTS:
            vals=duck[name]
            wmed=statistics.median([w for w,_ in vals])
            cmed=statistics.median([c for _,c in vals])
            cmin=min(c for _,c in vals)
            paired=statistics.median(
                [c/r for (_,c),r in zip(vals,ref)])
            line=(f"decomp {name}: duck wall_med "
                  f"{wmed:.1f}ms cpu_med {cmed:.1f}ms "
                  f"cpu_min {cmin:.1f} "
                  f"cpu_paired_vs_rare {paired:.3f} "
                  f"sidecar {side[name]}B "
                  f"cpu_vals="
                  f"{[round(c,1) for _,c in vals]}")
            if sqv[name]:
                swmed=statistics.median(
                    [w for w,_ in sqv[name]])
                scmed=statistics.median(
                    [c for _,c in sqv[name]])
                spaired=statistics.median(
                    [c/s for (_,c),(_,s)
                     in zip(vals,sqv[name])])
                line+=(f" | sqlite wall_med {swmed:.1f}ms "
                       f"cpu_med {scmed:.1f}ms "
                       f"cpu_ratio_med {cmed/scmed:.3f} "
                       f"cpu_ratio_paired {spaired:.3f} "
                       f"idx_delta "
                       f"{side[name+'|sqlite'][0]}B "
                       f"vocab {side[name+'|sqlite'][1]}")
            print(line)
    finally:
        shutil.rmtree(d,ignore_errors=True)
    print("loadavg_end",
          [round(x,2) for x in os.getloadavg()])
# ---- fold A/B section (opt-in: --fold-ab) ----
# Batch11 S8 paired reload hello/fold. See header.
def fold_ab_once(d,pristine,binary,env):
    duck=f"{d}/work.duck";sock=f"{d}/work.sock"
    for suffix in ("",".ftsidx",".serve.lock"):
        if os.path.exists(duck+suffix):os.remove(duck+suffix)
    shutil.copyfile(pristine,duck)
    proc,log,c,spawn_ms,hello_ms,t0=spawn_timed(
        d,duck,sock,binary=binary,env=env)
    try:
        # Daemon CPU (summed thread schedstat, the
        # decomp section's measure) around each put:
        # wall fold numbers go bimodal under the
        # shared-box CPU quota, CPU does not.
        cpu0=_daemon_cpu_ms(proc.pid)
        t=time.perf_counter()
        r=c.call("row_put","t","Tid0",
                 "Tupdated body 0 database cache","I0")
        first_ms=(time.perf_counter()-t)*1000
        assert r[1]==b"ok",r
        cpu1=_daemon_cpu_ms(proc.pid)
        t=time.perf_counter()
        r=c.call("row_put","t","Tid1",
                 "Tupdated body 1 database cache","I1")
        second_ms=(time.perf_counter()-t)*1000
        assert r[1]==b"ok",r
        cpu2=_daemon_cpu_ms(proc.pid)
        # fold equivalence guard, untimed: an
        # untouched row reads back byte-exact.
        r=c.call("row_get","t","1","id","Tid2")
        want=("T"+" ".join(WORDS[(2+j)%10]
                for j in range(24))+" row2").encode()
        assert r[1]==b"ok" and want in r,(r,want)
        total_ms=(time.perf_counter()-t0)*1000
    finally:
        stop_daemon(proc,log)
    return dict(spawn_ms=spawn_ms,hello_ms=hello_ms,
                first_put_ms=first_ms,
                second_put_ms=second_ms,
                fold_est_ms=first_ms-second_ms,
                first_cpu_ms=cpu1-cpu0,
                fold_cpu_est_ms=(cpu1-cpu0)-(cpu2-cpu1),
                total_ms=total_ms)
def fold_ab_main():
    if FOLD_AB=="self":
        sides=(("A",BIN,{"DUCK_RATTLE_FOLD_C":"off"}),
               ("B",BIN,{}))
        print("fold-ab self: A=BIN "
              "DUCK_RATTLE_FOLD_C=off B=BIN C fold "
              "kernel on")
    else:
        sides=(("A",BIN,None),("B",FOLD_AB,None))
        print(f"fold-ab binaries: A={BIN} B={FOLD_AB}")
    print("fold-ab: warmup2 +",REPS,
          "pairs, ABBA order, pristine clean-import "
          "corpus per run")
    print("loadavg_start",
          [round(x,2) for x in os.getloadavg()])
    d=os.path.join(BASE,"fold-ab")
    shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    try:
        corpus(f"{d}/s.db")
        subprocess.run([BIN,"import-sqlite",f"{d}/s.db",
                        f"{d}/clean.duck"],
            check=True,capture_output=True)
        pristine=f"{d}/clean.duck"
        print("fold-ab pristine bytes=",
              os.path.getsize(pristine),"sha=",
              sha256_file(pristine)[:16])
        pairs=[]
        for rep in range(2+REPS):
            order=sides if rep%2==0 else sides[::-1]
            got={}
            for tag,binary,env in order:
                got[tag]=fold_ab_once(
                    d,pristine,binary,env)
            pairs.append(got)
            print("fold-ab rep",rep,
                  "warmup" if rep<2 else "",
                  "A hello/first/fold",
                  round(got["A"]["hello_ms"],2),
                  round(got["A"]["first_put_ms"],2),
                  round(got["A"]["fold_est_ms"],2),
                  "A foldcpu",
                  round(got["A"]["fold_cpu_est_ms"],2),
                  "B hello/first/fold",
                  round(got["B"]["hello_ms"],2),
                  round(got["B"]["first_put_ms"],2),
                  round(got["B"]["fold_est_ms"],2),
                  "B foldcpu",
                  round(got["B"]["fold_cpu_est_ms"],2),
                  "loadavg",
                  [round(x,2) for x in os.getloadavg()])
        meas=pairs[2:]
        for tag in ("A","B"):
            for seg in ("spawn_ms","hello_ms",
                        "first_put_ms","second_put_ms",
                        "fold_est_ms","first_cpu_ms",
                        "fold_cpu_est_ms","total_ms"):
                print_vstats(f"fold-ab {tag} {seg}",
                             [p[tag][seg] for p in meas])
        for seg in ("hello_ms","first_put_ms",
                    "fold_est_ms","first_cpu_ms",
                    "fold_cpu_est_ms"):
            ratios=[p["B"][seg]/p["A"][seg]
                    for p in meas if p["A"][seg]>0]
            st=print_vstats(
                f"fold-ab paired B/A {seg} ratio",
                ratios,unit="")
            geo=math.exp(statistics.fmean(
                [math.log(r) for r in ratios]))
            trim=(sorted(ratios)[1:-1]
                  if len(ratios)>=5 else ratios)
            tgeo=math.exp(statistics.fmean(
                [math.log(r) for r in trim]))
            wins=sum(1 for r in ratios if r<1.0)
            print(f"fold-ab {seg}: median_ratio="
                  f"{st['median']:.4f} geomean_ratio="
                  f"{geo:.4f} trimmed_geomean_ratio="
                  f"{tgeo:.4f} B_faster_pairs="
                  f"{wins}/{len(ratios)}")
        print("fold-ab reading: fold_est/fold_cpu_est "
              "are first-second put (estimates); CPU "
              "(daemon schedstat) is the contention-"
              "resistant pair metric, wall goes bimodal "
              "under CPU quota; hello must stay ~1.0 "
              "(kernels are not on the hello path) -- "
              "a hello shift means load, not the fold. "
              "No verdict printed by design.")
    finally:
        shutil.rmtree(d,ignore_errors=True)
    print("loadavg_end",
          [round(x,2) for x in os.getloadavg()])

# ---- seal profile / seal A/B (batch16 S8) ----
_SEAL_STRIP=("OPENCODE_DUCK_SEALED_MODE",
             "OPENCODE_DUCK_KEY",
             "OPENCODE_DUCK_KEY_FILE")
def seal_child_env(env):
    e={k:v for k,v in os.environ.items()
       if k not in _SEAL_STRIP
       and not k.startswith("DUCK_RATTLE_")}
    if env:e.update(env)
    return e
def seal_run_timed(binary,args,env):
    r0=resource.getrusage(resource.RUSAGE_CHILDREN)
    t0=time.perf_counter()
    r=subprocess.run([binary]+args,capture_output=True,
                     env=seal_child_env(env))
    wall=(time.perf_counter()-t0)*1000
    r1=resource.getrusage(resource.RUSAGE_CHILDREN)
    cpu=((r1.ru_utime+r1.ru_stime)
         -(r0.ru_utime+r0.ru_stime))*1000
    assert r.returncode==0,(binary,args,
                            r.stderr[:300])
    return wall,cpu
def seal_once(d,duck,duck_sha,binary,env,tag):
    sealed=f"{d}/d.{tag}.sealed";out=f"{d}/d.{tag}.out"
    sw,sc=seal_run_timed(binary,["seal",duck,sealed],env)
    uw,uc=seal_run_timed(binary,["unseal",sealed,out],env)
    # Roundtrip guard, outside the timed sections:
    # unsealed bytes must be the input duck exactly.
    assert sha256_file(out)==duck_sha,tag
    return dict(seal_wall_ms=sw,unseal_wall_ms=uw,
                sum_wall_ms=sw+uw,seal_cpu_ms=sc,
                unseal_cpu_ms=uc,sum_cpu_ms=sc+uc,
                sealed_size=os.path.getsize(sealed))
def seal_prepare(d):
    shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    corpus(f"{d}/s.db")
    subprocess.run([BIN,"import-sqlite",f"{d}/s.db",
                    f"{d}/d.duck"],
        check=True,capture_output=True)
    duck=f"{d}/d.duck"
    print("seal corpus duck bytes=",
          os.path.getsize(duck),"sha=",
          sha256_file(duck)[:16])
    return duck,sha256_file(duck)
_SEAL_SEGS=("seal_wall_ms","unseal_wall_ms",
            "sum_wall_ms","seal_cpu_ms",
            "unseal_cpu_ms","sum_cpu_ms")
def seal_profile_main():
    arms=(("default",{}),
          ("no-overlap",
           {"DUCK_RATTLE_SEAL_OVERLAP":"off",
            "DUCK_RATTLE_UNSEAL_OVERLAP":"off"}),
          ("gcm-ctx-off",
           {"DUCK_RATTLE_GCM_CTX":"off"}),
          ("c0",{"DUCK_RATTLE_C":"0"}),
          ("none",
           {"OPENCODE_DUCK_SEALED_MODE":"none"}))
    print("seal-profile: warmup2 +",REPS,
          "reps/arm, round-robin interleaved, "
          "wall + child CPU per direction")
    print("loadavg_start",
          [round(x,2) for x in os.getloadavg()])
    d=os.path.join(BASE,"seal-profile")
    try:
        duck,duck_sha=seal_prepare(d)
        got={name:[] for name,_ in arms}
        for rep in range(2+REPS):
            # Rotate arm order per rep so a load
            # step mid-run does not land on one arm.
            k=rep%len(arms)
            for name,env in arms[k:]+arms[:k]:
                got[name].append(seal_once(
                    d,duck,duck_sha,BIN,env,name))
            print("seal-profile rep",rep,
                  "warmup" if rep<2 else "",
                  " ".join(
                      f"{name}="
                      f"{got[name][-1]['sum_wall_ms']:.1f}/"
                      f"{got[name][-1]['sum_cpu_ms']:.1f}cpu"
                      for name,_ in arms),
                  "loadavg",
                  [round(x,2) for x in os.getloadavg()])
        med={}
        for name,_ in arms:
            meas=got[name][2:]
            sizes={r["sealed_size"] for r in meas}
            print(f"seal-profile {name} sealed_size",
                  sorted(sizes))
            for seg in _SEAL_SEGS:
                st=print_vstats(
                    f"seal-profile {name} {seg}",
                    [r[seg] for r in meas])
                med[(name,seg)]=st["median"]
        for name,_ in arms[1:]:
            for seg in ("sum_wall_ms","sum_cpu_ms",
                        "seal_cpu_ms","unseal_cpu_ms"):
                print(f"seal-profile {name}/default "
                      f"{seg} median_ratio="
                      f"{med[(name,seg)]/med[('default',seg)]:.4f}"
                      " (interleaved reps, unpaired "
                      "medians)")
        print("seal-profile reading: none is the "
              "no-PBKDF2/no-GCM floor (read+MD5+"
              "write+spawn); c0 is pure-Rattle "
              "crypto; no-overlap removes the "
              "derive overlap. CPU is the pair "
              "metric under sibling load; wall "
              "medians need a quiet box. No "
              "verdict printed by design.")
    finally:
        shutil.rmtree(d,ignore_errors=True)
    print("loadavg_end",
          [round(x,2) for x in os.getloadavg()])
def seal_ab_main():
    if SEAL_AB=="self":
        sides=(("A",BIN,{}),
               ("B",BIN,{"DUCK_RATTLE_C":"0"}))
        print("seal-ab self: A=BIN default "
              "B=BIN DUCK_RATTLE_C=0")
    else:
        sides=(("A",BIN,{}),("B",SEAL_AB,{}))
        print(f"seal-ab binaries: A={BIN} "
              f"B={SEAL_AB}")
    print("seal-ab: warmup2 +",REPS,
          "pairs, ABBA order, wall + child CPU")
    print("loadavg_start",
          [round(x,2) for x in os.getloadavg()])
    d=os.path.join(BASE,"seal-ab")
    try:
        duck,duck_sha=seal_prepare(d)
        pairs=[]
        for rep in range(2+REPS):
            order=sides if rep%2==0 else sides[::-1]
            got={}
            for tag,binary,env in order:
                got[tag]=seal_once(d,duck,duck_sha,
                                   binary,env,tag)
            pairs.append(got)
            print("seal-ab rep",rep,
                  "warmup" if rep<2 else "",
                  "A sum",
                  round(got["A"]["sum_wall_ms"],1),
                  round(got["A"]["sum_cpu_ms"],1),
                  "B sum",
                  round(got["B"]["sum_wall_ms"],1),
                  round(got["B"]["sum_cpu_ms"],1),
                  "loadavg",
                  [round(x,2) for x in os.getloadavg()])
        meas=pairs[2:]
        for tag in ("A","B"):
            sizes={p[tag]["sealed_size"]
                   for p in meas}
            print(f"seal-ab {tag} sealed_size",
                  sorted(sizes))
            for seg in _SEAL_SEGS:
                print_vstats(f"seal-ab {tag} {seg}",
                             [p[tag][seg]
                              for p in meas])
        for seg in _SEAL_SEGS:
            ratios=[p["B"][seg]/p["A"][seg]
                    for p in meas if p["A"][seg]>0]
            st=print_vstats(
                f"seal-ab paired B/A {seg} ratio",
                ratios,unit="")
            geo=math.exp(statistics.fmean(
                [math.log(r) for r in ratios]))
            wins=sum(1 for r in ratios if r<1.0)
            print(f"seal-ab {seg}: median_ratio="
                  f"{st['median']:.4f} "
                  f"geomean_ratio={geo:.4f} "
                  f"B_faster_pairs={wins}/"
                  f"{len(ratios)}")
        print("seal-ab reading: CPU ratios are "
              "the contention-resistant pair "
              "metric; wall ratios need a quiet "
              "box (quota makes wall bimodal). "
              "Sealed sizes must match across "
              "sides; envelope bytes differ by "
              "random salt/nonces by design, "
              "roundtrip sha is the guard. No "
              "verdict printed by design.")
    finally:
        shutil.rmtree(d,ignore_errors=True)
    print("loadavg_end",
          [round(x,2) for x in os.getloadavg()])

# ---- mem-profile section (opt-in) ----
_MEM_STAGES=("fresh","update200","delete200",
    "restore200","conc8x50","fts_create","phrase",
    "bm25_1","bm25_x9","idle3s","retouch_search",
    "idle3s_2")
_MEM_STRIP=("OPENCODE_DUCK_FTS_DEMOTE",
    "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCHES",
    "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCH",
    "OPENCODE_DUCK_FTS_DEMOTE_IDLE_MS",
    "OPENCODE_DUCK_TABLE_EVICT_IDLE_MS",
    "OPENCODE_DUCK_IDLE_COMPACT",
    "OPENCODE_DUCK_CONN_IDLE_RELEASE",
    "OPENCODE_DUCK_RELEASE_KEPT_MS",
    "OPENCODE_DUCK_WRITE_RELEASE_EVERY")
def smaps_decomp(pid):
    # Pss by mapping class + page-type totals from
    # /proc/<pid>/smaps (KiB). exe-file is the
    # daemon binary's own mappings (resident code/
    # rodata pages dominate the idle floor); anon
    # is heap/stack; anything else is other-file.
    keys=("Pss","Rss","Private_Dirty",
          "Private_Clean","Shared_Clean",
          "Shared_Dirty","AnonHugePages","SwapPss")
    tot={k:0 for k in keys}
    cls_pss={"exe":0,"anon":0,"other":0}
    anon_sizes=[];cur=None
    for line in open(f"/proc/{pid}/smaps"):
        parts=line.split()
        if len(parts)>=5 and "-" in parts[0] \
                and len(parts[1])==4 \
                and parts[1][3] in "ps":
            path=parts[5] if len(parts)>5 else "[anon]"
            if path.startswith("["):
                cur="anon"
            elif path==os.path.realpath(BIN):
                cur="exe"
            else:
                cur="other"
            if cur=="anon":anon_sizes.append(0)
        elif cur and ":" in line:
            k,v=line.split(":",1);k=k.strip()
            if k in tot:
                try:n=int(v.split()[0])
                except (ValueError,IndexError):n=0
                tot[k]+=n
                if k=="Pss":
                    cls_pss[cur]+=n
                    if cur=="anon":
                        anon_sizes[-1]=n
    out=dict(tot)
    out["exe_pss"]=cls_pss["exe"]
    out["anon_pss"]=cls_pss["anon"]
    out["other_pss"]=cls_pss["other"]
    out["anon_maps"]=len(anon_sizes)
    out["anon_big"]=sorted(anon_sizes,
                           reverse=True)[:4]
    out["threads"]=len(os.listdir(f"/proc/{pid}/task"))
    return out
def mem_once(d,pristine,env,pause):
    duck=f"{d}/work.duck";sock=f"{d}/work.sock"
    for suffix in ("",".ftsidx",".serve.lock"):
        if os.path.exists(duck+suffix):
            os.remove(duck+suffix)
    shutil.copyfile(pristine,duck)
    full={k:None for k in _MEM_STRIP}
    full.update(env)
    proc,log,c,_,_,_=spawn_timed(d,duck,sock,env=full)
    stages={}
    def stage(name,ms=None):
        m=smaps_decomp(proc.pid);m["op_ms"]=ms
        stages[name]=m
    try:
        stage("fresh")
        t=time.perf_counter()
        for i in range(200):
            r=c.call("row_put","t",f"Tid{i}",
                f"Tupdated body {i} database cache",
                "I"+str(i))
            assert r[1]==b"ok",r[:4]
        stage("update200",(time.perf_counter()-t)*1000)
        t=time.perf_counter()
        for i in range(200):
            r=c.call("row_delete_keys","t","1","id",
                     f"Tid{i}")
            assert r[1]==b"ok",r[:4]
        stage("delete200",(time.perf_counter()-t)*1000)
        t=time.perf_counter()
        for i in range(200):
            r=c.call("row_put","t",f"Tid{i}",
                f"Trestored body {i} database cache",
                "I"+str(i))
            assert r[1]==b"ok",r[:4]
        stage("restore200",(time.perf_counter()-t)*1000)
        if pause:
            # Conn idle release slice is 250ms; 0.4s
            # lets it fire once (kept segments back)
            # without reaching the 2s demote/evict.
            time.sleep(0.4)
            stage("restore200_pause04")
        r=c.call("create_table","kv","key","value",
                 "time_created","time_updated")
        assert r[1]==b"ok",r[:4]
        errs=[]
        def worker(k):
            try:
                cc=Client(sock);cc.call("hello","1")
                for i in range(50):
                    r=cc.call("kv_set",f"k{k}-{i}",
                              f"v{i}")
                    assert r[1]==b"ok",r[:4]
            except BaseException as e:errs.append(e)
        t=time.perf_counter()
        ths=[threading.Thread(target=worker,args=(k,))
             for k in range(8)]
        [x.start() for x in ths]
        [x.join() for x in ths]
        assert not errs,errs
        stage("conc8x50",(time.perf_counter()-t)*1000)
        t=time.perf_counter()
        r=c.call("fts_create","ft","t","body")
        assert r[1]==b"ok",r[:4]
        stage("fts_create",(time.perf_counter()-t)*1000)
        ms,hits=timed_query(c,"fts_search",
                            '"database cache"')
        assert hits==10,hits
        stage("phrase",ms)
        ms,hits=timed_query(c,"fts_bm25","database")
        assert hits==10,hits
        stage("bm25_1",ms)
        t=time.perf_counter()
        for _ in range(8):
            timed_query(c,"fts_bm25","database")
        stage("bm25_x9",(time.perf_counter()-t)*1000)
        time.sleep(3);stage("idle3s")
        ms,hits=timed_query(c,"fts_bm25","database")
        assert hits==10,hits
        stage("retouch_search",ms)
        time.sleep(3);stage("idle3s_2")
    finally:
        stop_daemon(proc,log)
    return stages
def mem_profile_main():
    arms=(("default",{},False),
          ("wrel0",
           {"OPENCODE_DUCK_WRITE_RELEASE_EVERY":"0"},
           False),
          ("demote1",
           {"OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCHES":
            "1"},False),
          ("noevict",
           {"OPENCODE_DUCK_TABLE_EVICT_IDLE_MS":"0"},
           False),
          ("pause04",{},True))
    print("mem-profile: hot/idle Pss decomposition,",
          IDLE_REPS,"reps/arm (no warmup), "
          "round-robin interleaved; KiB")
    print("loadavg_start",
          [round(x,2) for x in os.getloadavg()])
    d=os.path.join(BASE,"mem-profile")
    shutil.rmtree(d,ignore_errors=True)
    os.makedirs(d)
    try:
        corpus(f"{d}/s.db")
        subprocess.run([BIN,"import-sqlite",
                        f"{d}/s.db",f"{d}/pristine.duck"],
            check=True,capture_output=True)
        print("mem-profile corpus duck_bytes",
              os.path.getsize(f"{d}/pristine.duck"),
              "sha",sha256_file(f"{d}/pristine.duck")[:16])
        got={name:[] for name,_,_ in arms}
        for rep in range(IDLE_REPS):
            k=rep%len(arms)
            for name,env,pause in arms[k:]+arms[:k]:
                got[name].append(mem_once(
                    d,f"{d}/pristine.duck",env,pause))
            print("mem-profile rep",rep," ".join(
                f"{name} fts="
                f"{got[name][-1]['fts_create']['Pss']} "
                f"search="
                f"{got[name][-1]['bm25_x9']['Pss']} "
                f"idle="
                f"{got[name][-1]['idle3s']['Pss']}"
                for name,_,_ in arms),
                "loadavg",
                [round(x,2) for x in os.getloadavg()])
        med={}
        for name,_,_ in arms:
            print(f"mem-profile {name}:")
            for stage in _MEM_STAGES:
                runs=got[name]
                m=lambda f:statistics.median(
                    [r[stage][f] for r in runs])
                med[(name,stage)]=m("Pss")
                vals=[r[stage]["Pss"] for r in runs]
                ms=[r[stage]["op_ms"] for r in runs
                    if r[stage]["op_ms"] is not None]
                print(f" {stage:16s} pss={m('Pss'):.0f} "
                      f"vals={vals} "
                      f"anon={m('anon_pss'):.0f} "
                      f"exe={m('exe_pss'):.0f} "
                      f"other={m('other_pss'):.0f} "
                      f"pd={m('Private_Dirty'):.0f} "
                      f"pc={m('Private_Clean'):.0f} "
                      f"ahp={m('AnonHugePages'):.0f} "
                      f"anon_maps={m('anon_maps'):.0f} "
                      f"thr={m('threads'):.0f} "
                      f"big={runs[0][stage]['anon_big']}"
                      +(f" op_ms_med="
                        f"{statistics.median(ms):.2f}"
                        if ms else ""))
            if name=="pause04":
                vals=[r["restore200_pause04"]["Pss"]
                      for r in got[name]]
                print(f" {'restore200_pause04':16s} "
                      f"pss_med="
                      f"{statistics.median(vals):.0f} "
                      f"vals={vals}")
        print("mem-profile default stage deltas "
              "(median Pss KiB):")
        for a,b,why in (
            ("update200","delete200",
             "eq-delete hidden index build + kept"),
            ("delete200","restore200","restore puts"),
            ("restore200","conc8x50",
             "kv create + 8 conn heaps"),
            ("conc8x50","fts_create",
             "packed form + build re-touch, net of "
             "create demote release"),
            ("fts_create","bm25_x9",
             "search transients kept"),
            ("bm25_x9","idle3s",
             "demote+evict+release"),
            ("idle3s","retouch_search",
             "rematerialize + packed reload"),
            ("retouch_search","idle3s_2",
             "second idle floor vs first")):
            print(f" {b}-{a} = "
                  f"{med[('default',b)]-med[('default',a)]:+.0f}"
                  f" ({why})")
        for name,_,_ in arms[1:]:
            for stage in ("update200","delete200",
                          "restore200","conc8x50",
                          "fts_create","bm25_1",
                          "bm25_x9","idle3s",
                          "retouch_search","idle3s_2"):
                diffs=[got[name][i][stage]["Pss"]
                       -got["default"][i][stage]["Pss"]
                       for i in range(IDLE_REPS)]
                print(f"mem-profile paired "
                      f"{name}-default {stage}: "
                      f"median_diff_kib="
                      f"{statistics.median(diffs):+.0f} "
                      f"diffs={diffs}")
        print("mem-profile reading: exe_pss at "
              "idle3s is resident code/rodata and "
              "bounds app-layer idle wins; the "
              "pause04 conc8x50 delta is kept-but-"
              "free segments at that stage, and its "
              "fts_create/bm25_x9 delta shows how "
              "much of that the build/search "
              "re-touches. pd/pc split depends on "
              "the exe filesystem (a tmpfs exe "
              "counts its file pages Private_Dirty, "
              "pc~0). update200/delete200 vals are "
              "bimodal under THP segment placement; "
              "read vals, not only medians. No "
              "verdict printed by design.")
    finally:
        shutil.rmtree(d,ignore_errors=True)
    print("loadavg_end",
          [round(x,2) for x in os.getloadavg()])

if DISK:
    disk_main();sys.exit(0)
if not EXTENDED_ONLY and not (HARDENED and not EXTENDED) \
        and not (DECOMP and not EXTENDED) and not FOLD_AB \
        and not SEAL_PROFILE and not SEAL_AB \
        and not MEM_PROFILE:
    res=[run_once(f"r{i}") for i in range(7)]
    for k in res[0]:
        if isinstance(res[0][k],(int,float)):
            vals=[r[k] for r in res[2:]]
            print(k,"median",round(statistics.median(vals),2),"vals",[round(v,1) for v in vals])
    print("stats",res[-1]["stats"])
    d=os.path.join(BASE,"seal");shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    corpus(f"{d}/s.db");subprocess.run([BIN,"import-sqlite",f"{d}/s.db",f"{d}/d.duck"],check=True,capture_output=True)
    print("duck size",os.path.getsize(f"{d}/d.duck"))
    seal=[]
    for _ in range(7):
        t0=time.perf_counter()
        subprocess.run([BIN,"seal",f"{d}/d.duck",f"{d}/d.sealed"],check=True,capture_output=True)
        subprocess.run([BIN,"unseal",f"{d}/d.sealed",f"{d}/d.out"],check=True,capture_output=True)
        seal.append((time.perf_counter()-t0)*1000)
    print("seal_unseal median",round(statistics.median(seal[2:]),1),"vals",[round(v,1) for v in seal[2:]])
if EXTENDED:
    extended_main()
if HARDENED:
    hardened_main()
if DECOMP:
    decomp_main()
if FOLD_AB:
    fold_ab_main()
if SEAL_PROFILE:
    seal_profile_main()
if SEAL_AB:
    seal_ab_main()
if MEM_PROFILE:
    mem_profile_main()
shutil.rmtree(BASE,ignore_errors=True)
