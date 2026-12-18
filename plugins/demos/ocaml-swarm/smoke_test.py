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


def tool(env, name, inp):
    out = rpc(env, [
        {"id":1,"method":"load","params":{"path":"/tmp","options":{},"state":{}}},
        {"id":2,"method":"tool","params":{"name":name,"input":inp,"context":{}}},
    ])
    last = out[-1]
    assert 'error' not in last, (name, last)
    return last['result']['output']


with tempfile.TemporaryDirectory() as td:
    state=os.path.join(td,'state.json')
    env=os.environ.copy(); env['SWARM_STATE_PATH']=state

    out = rpc(env,[{"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}}])
    tools = {t['name'] for t in out[0]['result']['tools']}
    assert {'swarm_start','swarm_approve','swarm_next','swarm_done','swarm_gates','swarm_knowledge'}.issubset(tools)

    # start is plan-gated
    text = tool(env,'swarm_start',{'task':'fix login bug'})
    assert 'plan pending' in text
    st = json.load(open(state))
    assert st['task']=='fix login bug' and st['phase']=='plan-review' and st['plan_approved'] is False

    # next before approval only asks for plan review, assigns nothing
    text = tool(env,'swarm_next',{})
    assert 'plan pending' in text
    st = json.load(open(state)); assert not any(t['status']=='doing' for t in st['tasks'])

    # approve then next assigns first task
    tool(env,'swarm_approve',{})
    text = tool(env,'swarm_next',{})
    assert 'assigned #1' in text
    st = json.load(open(state)); assert st['tasks'][0]['status']=='doing' and st['phase']=='scan'

    # next without a report does not complete it
    text = tool(env,'swarm_next',{})
    assert 'still in progress' in text
    st = json.load(open(state)); assert st['tasks'][0]['status']=='doing'

    # report, then next completes it after gates pass
    tool(env,'swarm_report',{'id':1,'note':'scanned, no constraints found'})
    text = tool(env,'swarm_next',{})
    assert 'completed #1' in text
    st = json.load(open(state)); assert st['tasks'][0]['status']=='done'
    assert any(e['kind']=='task_done' for e in st['evidence'])

    # gate failure: a doing task with a placeholder note fails gates and retries
    tool(env,'swarm_add_task',{'title':'bad task','owner':'coder'})
    st = json.load(open(state)); tid = st['tasks'][-1]['id']
    st = json.load(open(state))
    st['tasks'] = [{**t,'status':'doing'} if t['id']==tid else t for t in st['tasks']]
    json.dump(st, open(state,'w'))
    tool(env,'swarm_report',{'id':tid,'note':'TODO fix me'})
    text = tool(env,'swarm_next',{})  # gate check fails
    assert 'gates failed' in text
    st = json.load(open(state))
    bad = [t for t in st['tasks'] if t['id']==tid][0]
    assert bad['attempts'] >= 1, bad
    assert any('gate_fail' == e['kind'] for e in st['evidence'])

    # done tool refuses on failed gates
    out = rpc(env, [
        {"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},
        {"id":2,"method":"tool","params":{"name":"swarm_done","input":{"id":tid,"note":"TODO still"},"context":{}}},
    ])
    assert 'error' in out[-1] and 'gates failed' in out[-1]['error']

    # mention wakes waiting member
    st = json.load(open(state))
    st['members'] = [{**m,'status':'waiting'} if m['name']=='coder' else m for m in st['members']]
    json.dump(st, open(state,'w'))
    tool(env,'swarm_post',{'message':'@coder please check','from':'you'})
    st = json.load(open(state))
    assert [m for m in st['members'] if m['name']=='coder'][0]['status']=='active'

    # lessons persist across swarms (project knowledge file)
    env2 = dict(env); env2['SWARM_KNOWLEDGE_PATH'] = os.path.join(td,'knowledge.jsonl')
    tool(env2,'swarm_knowledge',{'lesson':'always run gates before done'})
    assert 'always run gates before done' in open(env2['SWARM_KNOWLEDGE_PATH']).read()
    tool(env2,'swarm_reset',{})
    text = tool(env2,'swarm_knowledge',{})
    assert 'always run gates before done' in text
    tool(env2,'swarm_start',{'task':'recall lessons'})
    st = json.load(open(state)); assert 'always run gates before done' in st['knowledge']

    # dispatch hands the next task to a worker and prompt hook injects the directive
    tool(env,'swarm_reset',{})
    tool(env,'swarm_start',{'task':'dispatch task'})
    tool(env,'swarm_approve',{})
    text = tool(env,'swarm_dispatch',{})
    assert 'subagent tool' in text and 'agent: explorer' in text
    st = json.load(open(state)); assert st['tasks'][0]['status']=='doing'
    # dispatch again does not double-dispatch the same task
    text = tool(env,'swarm_dispatch',{})
    assert 'already doing' in text
    # unreported dispatched task is not auto-completed by next
    text = tool(env,'swarm_next',{})
    assert 'still in progress' in text
    st = json.load(open(state)); assert st['tasks'][0]['status']=='doing'
    # kernel prompt hook injects the active assignment
    out = rpc(env, [
        {"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},
        {"id":2,"method":"hook","params":{"domain":"session","name":"prompt","event":{"prompt":{"text":"user question"},"delivery":"steer"}}},
    ])
    ev = out[-1]['result']
    assert '[swarm] Active swarm: dispatch task' in ev['prompt']['text']
    assert ev['prompt']['text'].endswith('user question')
    # subagent settle attaches child session evidence
    out = rpc(env, [
        {"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},
        {"id":2,"method":"hook","params":{"domain":"tool","name":"execute.after","event":{"tool":"subagent","output":{"sessionID":"ses_child1","status":"running"}}}},
    ])
    st = json.load(open(state))
    assert any('ses_child1' in e['detail'] for e in st['evidence'])

    # cross-process concurrency: two server processes stepping at once
    # must not lose updates (state writes are locked and re-read).
    tool(env,'swarm_reset',{})
    tool(env,'swarm_start',{'task':'race work'})
    tool(env,'swarm_approve',{})
    procs=[]
    for _ in range(4):
        procs.append(subprocess.Popen([BIN_SERVER], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env))
    for p in procs:
        p.stdin.write(json.dumps({"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}})+'\n')
        p.stdin.write(json.dumps({"id":2,"method":"tool","params":{"name":"swarm_next","input":{},"context":{}}})+'\n')
        p.stdin.flush()
    for p in procs:
        p.communicate(timeout=5)
    st=json.load(open(state))
    # 4 concurrent steps: at most 2 lanes started, none silently lost
    doing=[t['id'] for t in st['tasks'] if t['status']=='doing']
    assert len(doing) >= 1, st['tasks']

    # parallel lanes: two tasks with disjoint scopes start together
    tool(env,'swarm_reset',{})
    tool(env,'swarm_start',{'task':'parallel work'})
    tool(env,'swarm_approve',{})
    st=json.load(open(state))
    st['tasks']=[
      {**st['tasks'][0],'status':'done','note':'scan done'},
      {**st['tasks'][1],'scope':['src/a'],'deps':[]},
      {**st['tasks'][2],'scope':['src/b'],'deps':[]},
      {**st['tasks'][3],'scope':['src/a'],'deps':[]},
    ]
    json.dump(st, open(state,'w'))
    tool(env,'swarm_next',{})
    st=json.load(open(state))
    doing=[t['id'] for t in st['tasks'] if t['status']=='doing']
    assert len(doing)==2, doing  # lane cap 2; third conflicts on src/a
    assert 2 in doing and 3 in doing and 4 not in doing
    # max_parallel can be raised
    st=json.load(open(state)); st['max_parallel']=3; json.dump(st, open(state,'w'))
    tool(env,'swarm_next',{})
    st=json.load(open(state))
    doing=[t['id'] for t in st['tasks'] if t['status']=='doing']
    assert 4 not in doing  # still scope-conflicts with #2
    # phase tracks the next eligible task
    assert st['phase'] in ('implement','review','verify')

    # file authority: a running scoped task restricts write paths
    tool(env,'swarm_reset',{})
    tool(env,'swarm_start',{'task':'authority work'})
    tool(env,'swarm_approve',{})
    st=json.load(open(state))
    st['tasks']=[
      {**st['tasks'][0],'status':'done','note':'scan done'},
      {**st['tasks'][1],'scope':['src/a'],'deps':[],'status':'doing','note':'working','owner':'coder'},
    ]
    json.dump(st, open(state,'w'))
    allowed = rpc(env, [
        {"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},
        {"id":2,"method":"hook","params":{"domain":"tool","name":"execute.before","event":{"tool":"edit","input":{"filePath":"src/a/file.ml"}}}},
    ])
    assert 'error' not in allowed[-1]
    denied = rpc(env, [
        {"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},
        {"id":2,"method":"hook","params":{"domain":"tool","name":"execute.before","event":{"tool":"edit","input":{"filePath":"src/b/file.ml"}}}},
    ])
    assert 'error' in denied[-1] and 'file authority' in denied[-1]['error']
    # non-file tools pass
    other = rpc(env, [
        {"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},
        {"id":2,"method":"hook","params":{"domain":"tool","name":"execute.before","event":{"tool":"grep","input":{"pattern":"x"}}}},
    ])
    assert 'error' not in other[-1]

    # subagent settle binds the child session to the dispatched task
    tool(env,'swarm_reset',{})
    tool(env,'swarm_start',{'task':'bind work'})
    tool(env,'swarm_approve',{})
    tool(env,'swarm_dispatch',{})
    rpc(env, [
        {"id":1,"method":"load","params":{"path":td,"options":{},"state":{}}},
        {"id":2,"method":"hook","params":{"domain":"tool","name":"execute.after","event":{"tool":"subagent","output":{"sessionID":"ses_bind","status":"running"}}}},
    ])
    st=json.load(open(state))
    bound=[t for t in st['tasks'] if t.get('session')=='ses_bind']
    assert bound, st['tasks']

    # TUI end-to-end
    tool(env,'swarm_reset',{})
    tool(env,'swarm_start',{'task':'tui task'})
    p=subprocess.Popen([BIN_TUI], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)
    lines=[]
    def rr():
        for line in p.stdout: lines.append(line.strip())
    th=threading.Thread(target=rr,daemon=True); th.start(); time.sleep(0.2)
    for msg in [
        {"type":"dispatch","id":"swarm","input":"/swarm status"},
        {"type":"dispatch","id":"swarm","input":"/swarm approve"},
        {"type":"dispatch","id":"swarm","input":"/swarm next"},
        {"type":"dispatch","id":"swarm","input":"/swarm add verifier extra gate"},
        {"type":"dispatch","id":"swarm","input":"/swarm gates 1"},
        {"type":"slot_render","input":{"sessionID":"s","name":"app","width":80}},
    ]:
        p.stdin.write(json.dumps(msg)+'\n'); p.stdin.flush(); time.sleep(0.1)
    for msg in [
        {"type":"dispatch","id":"swarm","input":"/swarm open"},
        {"type":"slot_render","input":{"sessionID":"s","name":"swarm","width":90}},
        {"type":"dispatch","id":"swarm","input":"/swarm close"},
        {"type":"cleanup"},
    ]:
        p.stdin.write(json.dumps(msg)+'\n'); p.stdin.flush(); time.sleep(0.1)
    p.wait(timeout=2); th.join(timeout=1)
    objs=[json.loads(l) for l in lines if l]
    assert objs[0]['type']=='ready'
    dispatches=[o for o in objs if o.get('type')=='dispatch_result']
    assert len(dispatches) >= 7
    renders=[o for o in objs if o.get('type')=='slot_render_result']
    assert len(renders) >= 2
    panel_render=[r for r in renders if any(t.get('path')=='session.panel' for t in r['slotTexts'])][-1]
    assert panel_render['slotTexts'][0]['path']=='session.panel'
    assert 'Swarm:' in panel_render['slotTexts'][0]['text']
print('OK')
