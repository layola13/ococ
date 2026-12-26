# Regression (audit 2026-12-26): swarm state reads leaked the
# swarm.json.lock fd per transaction (+3 FD per pool.list).
# Build plugins/swarm first, then run this; FD counts must stay flat.
import subprocess, json, os, select, sys
env=dict(os.environ, SWARM_STATE="/tmp/swarm-fd2/swarm.json", HOME="/tmp/swarm-fd-home")
os.makedirs("/tmp/swarm-fd2",exist_ok=True)
p=subprocess.Popen([os.path.join(os.path.dirname(os.path.abspath(__file__)),"..","plugins","swarm","server")],stdin=subprocess.PIPE,stdout=subprocess.PIPE,env=env)
buf=b""
def readline(timeout=10):
    global buf
    while b"\n" not in buf:
        r,_,_=select.select([p.stdout],[],[],timeout)
        if not r: raise TimeoutError("no line, buf=%r"%buf)
        chunk=os.read(p.stdout.fileno(),65536)
        if not chunk: raise EOFError
        buf+=chunk
    line,buf=buf.split(b"\n",1); return line.decode()
def call(i,method,params):
    p.stdin.write((json.dumps({"id":i,"method":method,"params":params})+"\n").encode()); p.stdin.flush()
    while True:
        msg=json.loads(readline())
        if "method" in msg:
            p.stdin.write((json.dumps({"reverse_id":msg.get("reverse_id"),"result":{"state":"running","ok":True}})+"\n").encode()); p.stdin.flush(); continue
        if msg.get("id")==i: return msg
print(call(0,"describe",{}),flush=True)
print(str(call(1,"load",{}))[:150],flush=True)
def fds(): return len(os.listdir(f"/proc/{p.pid}/fd"))
for action in ["pool.list","board.list","quota","config"]:
    before=fds()
    for i in range(100):
        r=call(100+i,"tool",{"name":"swarm","input":{"action":action},"context":{}})
    print(action,before,"->",fds(),str(r)[:80],flush=True)
p.kill()
