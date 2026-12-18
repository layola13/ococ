import json, os, subprocess, tempfile, threading, time

BIN_SERVER='/tmp/ocaml-swarm-server'
BIN_TUI='/tmp/ocaml-swarm-tui'


def rpc(env, msgs):
    p=subprocess.Popen([BIN_SERVER], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)
    out=[]
    def r():
        for line in p.stdout:
            out.append(line.strip())
    t=threading.Thread(target=r,daemon=True); t.start()
    for m in msgs:
        p.stdin.write(json.dumps(m)+'\n'); p.stdin.flush(); time.sleep(0.1)
    try: p.stdin.close()
    except: pass
    p.wait(timeout=2); t.join(timeout=1)
    return [json.loads(l) for l in out if l]


with tempfile.TemporaryDirectory() as td:
    state=os.path.join(td,'state.json')
    env=os.environ.copy(); env['SWARM_STATE_PATH']=state
    out=rpc(env,[{"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}}])
    tools={t['name'] for t in out[0]['result']['tools']}
    assert {'swarm_start','swarm_status','swarm_next','swarm_post','swarm_add_task','swarm_done','swarm_auto'}.issubset(tools)
    out=rpc(env,[{"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},{"id":2,"method":"tool","params":{"name":"swarm_start","input":{"task":"fix login bug"},"context":{}}}])
    assert 'swarm started' in out[-1]['result']['output']
    rpc(env,[{"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},{"id":2,"method":"tool","params":{"name":"swarm_next","input":{},"context":{}}}])
    st=json.load(open(state)); assert st['tasks'][0]['status']=='doing'
    rpc(env,[{"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},{"id":2,"method":"tool","params":{"name":"swarm_next","input":{},"context":{}}}])
    st=json.load(open(state)); assert st['tasks'][0]['status']=='done'
    st['members']=[{**m,'status':'waiting'} if m['name']=='coder' else m for m in st['members']]; json.dump(st,open(state,'w'))
    rpc(env,[{"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},{"id":2,"method":"tool","params":{"name":"swarm_post","input":{"message":"@coder please check","from":"you"},"context":{}}}])
    st=json.load(open(state)); assert [m for m in st['members'] if m['name']=='coder'][0]['status']=='active'
    rpc(env,[{"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},{"id":2,"method":"tool","params":{"name":"swarm_reset","input":{},"context":{}}},{"id":3,"method":"tool","params":{"name":"swarm_start","input":{"task":"auto task"},"context":{}}},{"id":4,"method":"hook","params":{"domain":"session","name":"prompt","event":{"text":"hello"}}}])
    st=json.load(open(state)); assert st['tasks'][0]['status'] in ('doing','done')
    p=subprocess.Popen([BIN_TUI], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)
    lines=[]
    def rr():
        for line in p.stdout: lines.append(line.strip())
    th=threading.Thread(target=rr,daemon=True); th.start(); time.sleep(0.2)
    for msg in [{"type":"dispatch","id":"swarm","input":"/swarm status"},{"type":"slot_render","input":{"sessionID":"s","name":"app","width":80}},{"type":"cleanup"}]:
        p.stdin.write(json.dumps(msg)+'\n'); p.stdin.flush(); time.sleep(0.1)
    p.wait(timeout=2); th.join(timeout=1)
    objs=[json.loads(l) for l in lines if l]
    assert objs[0]['type']=='ready'
    assert any(o.get('type')=='dispatch_result' for o in objs)
    assert any(o.get('type')=='slot_render_result' for o in objs)
print('OK')
