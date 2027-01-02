#!/usr/bin/env python3
# Synthetic perf bench: 20k rows, warmup2+5 median.
# Usage: bench_perf.py <duck-rattle-binary> [workdir] [--disk]
# Default (no --disk): full duck bench below, unchanged.
# --disk: focused same-directory duck-vs-sqlite ack bench
# (update200 + conc8x50 only) so fsync cost is whatever
# the workdir filesystem really charges -- point workdir
# at a real-disk directory (default ~/workspace/duck-
# rattle-bench-disk) instead of tmpfs /tmp. sqlite runs
# WAL + synchronous=FULL, one commit per op, in-process;
# duck runs through the daemon (ack after fsync, group
# commit for conc). workdir is scratch: removed at exit.
import socket,struct,subprocess,os,time,statistics,sqlite3,shutil,sys,threading
BIN=sys.argv[1]
_args=[a for a in sys.argv[2:] if a!="--disk"]
DISK=len(_args)!=len(sys.argv[2:])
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
def run_once(tag):
    d=os.path.join(BASE,tag);shutil.rmtree(d,ignore_errors=True);os.makedirs(d)
    corpus(f"{d}/s.db")
    t0=time.perf_counter();subprocess.run([BIN,"import-sqlite",f"{d}/s.db",f"{d}/d.duck"],check=True,capture_output=True);imp=(time.perf_counter()-t0)*1000
    sock=f"{d}/d.sock"
    proc=subprocess.Popen([BIN,"serve",f"{d}/d.duck",sock],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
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
        proc.kill();shutil.rmtree(d,ignore_errors=True)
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
    proc=subprocess.Popen([BIN,"serve",f"{d}/d.duck",sock],
        stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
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
        proc.kill();proc.wait()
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
if DISK:
    disk_main();sys.exit(0)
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
shutil.rmtree(BASE,ignore_errors=True)
