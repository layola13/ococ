#!/usr/bin/env python3
# Synthetic perf bench: 20k rows, warmup2+5 median.
# Usage: bench_perf.py <duck-rattle-binary> [workdir]
import socket,struct,subprocess,os,time,statistics,sqlite3,shutil,sys,threading
BIN=sys.argv[1]
BASE=sys.argv[2] if len(sys.argv)>2 else "/tmp/duck-rattle-bench"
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
