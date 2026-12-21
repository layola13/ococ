#!/usr/bin/env python3
"""AE11-S14-PRE oracle row-set runner.

Extracts the 21 modules lib/ gained at the 181 baseline
(e5af76204ac321e545ba905b472d30f57ea6de2b) plus the real
json.ml/global_paths.ml verbatim from git, compiles them with
oracle_driver.ml against the minimal dependency stubs in
stubs/ (ocamlopt, OCaml 4.14.1), runs the oracle TWICE under a
fixed environment, and requires both runs byte-identical and
equal to expected.txt.

Evidence goes to $EVIDENCE or <repo>/../ae11-evidence-s14-pre.
The 181 commit must be present in the local object store
(it is an ancestor of main; fetch first if missing).
"""
import os, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, '..', '..', '..'))
SIBLING = os.path.dirname(REPO)
EVIDENCE = os.environ.get(
    'EVIDENCE', os.path.join(SIBLING, 'ae11-evidence-s14-pre'))
WORK = os.path.join(EVIDENCE, 'oracle-work')
REV = os.environ.get(
    'S14PRE_REV', 'e5af76204ac321e545ba905b472d30f57ea6de2b')

MODULES = [
    'browser_connection', 'browser_rpc', 'browser_tools',
    'claude_agent', 'claude_agent_proc', 'codex_clean',
    'context_usage', 'frontend_plugin', 'gc_policy',
    'hashcons_obj', 'html_entities', 'job_recovery', 'memdiag',
    'port_owner', 'prompt_guard', 'proxy_flag', 'session_claim',
    'shutdown_deadline', 'startup_target', 'tui_find',
    'tui_program_status',
]
REAL_DEPS = ['json', 'global_paths']
STUBS = [
    'message', 'models_catalog', 'turn', 'permission',
    'media_lowering', 'sqlite_store', 'background_jobs',
    'provider_bedrock', 'provider_plugins', 'tui_util',
    'service', 'pty', 'video_generation',
]
# compile order: deps first, then modules in dependency order
ORDER = (REAL_DEPS + STUBS + [
    'prompt_guard', 'startup_target', 'codex_clean',
    'hashcons_obj', 'shutdown_deadline', 'context_usage',
    'tui_find', 'memdiag', 'session_claim', 'frontend_plugin',
    'port_owner', 'gc_policy', 'tui_program_status',
    'claude_agent_proc', 'job_recovery', 'html_entities',
    'proxy_flag', 'browser_connection', 'browser_rpc',
    'claude_agent', 'browser_tools', 'oracle_driver',
])

def run(cmd, log, env=None, timeout=600):
    with open(log, 'wb') as lf:
        p = subprocess.run(cmd, cwd=WORK, env=env, timeout=timeout,
                           stdout=lf, stderr=lf)
    if p.returncode != 0:
        print(f'FAILED rc={p.returncode}: {" ".join(cmd)}')
        print('\n'.join(open(log, errors='replace').read()
                        .splitlines()[-10:]))
        sys.exit(1)
    return p

def main():
    os.makedirs(WORK, exist_ok=True)
    for name in REAL_DEPS + MODULES:
        src = subprocess.run(
            ['git', '-C', REPO, 'show', f'{REV}:lib/{name}.ml'],
            capture_output=True, timeout=120)
        if src.returncode != 0:
            print(f'FAILED extract {name} at {REV}: '
                  f'{src.stderr.decode(errors="replace")[:200]}')
            sys.exit(1)
        open(os.path.join(WORK, name + '.ml'), 'wb').write(src.stdout)
    for name in STUBS:
        data = open(os.path.join(HERE, 'stubs', name + '.ml'), 'rb').read()
        open(os.path.join(WORK, name + '.ml'), 'wb').write(data)
    for extra in ['oracle_driver.ml']:
        data = open(os.path.join(HERE, extra), 'rb').read()
        open(os.path.join(WORK, extra), 'wb').write(data)
    cstub = open(os.path.join(HERE, 'stubs', 'gc_policy_stubs.c'),
                 'rb').read()
    open(os.path.join(WORK, 'gc_policy_stubs.c'), 'wb').write(cstub)
    print(f'extracted {len(MODULES)} modules + {len(REAL_DEPS)} real '
          f'deps at {REV[:8]}, {len(STUBS)} stubs')

    run(['ocamlopt', '-thread', '-c'] + [n + '.ml' for n in ORDER],
        os.path.join(EVIDENCE, 'oracle-compile.log'))
    run(['ocamlopt', '-thread', '-o', 'oracle', 'unix.cmxa',
         'threads.cmxa', 'gc_policy_stubs.c'] +
        [n + '.cmx' for n in ORDER],
        os.path.join(EVIDENCE, 'oracle-link.log'))
    print('oracle compiled (ocamlopt)')

    env = dict(os.environ)
    env.update({
        'HOME': '/home/oracle',
        'XDG_CONFIG_HOME': '/home/oracle/.config',
        'XDG_DATA_HOME': '/home/oracle/.local/share',
        'XDG_CACHE_HOME': '/home/oracle/.cache',
        'XDG_STATE_HOME': '/home/oracle/.local/state',
        'OPENCODE_MEM': '64',
    })
    env.pop('OPENCODE_LOW_MEM', None)
    env.pop('OPENCODE_CONFIG_DIR', None)
    outputs = []
    for i in (1, 2):
        p = subprocess.run([os.path.join(WORK, 'oracle')],
                           capture_output=True, env=env, timeout=120)
        if p.returncode != 0:
            print(f'FAILED oracle run {i} rc={p.returncode}')
            print(p.stderr.decode(errors='replace')[-500:])
            sys.exit(1)
        outputs.append(p.stdout)
        open(os.path.join(EVIDENCE, f'oracle-run{i}.txt'), 'wb') \
            .write(p.stdout)
    if outputs[0] != outputs[1]:
        print('FAILED oracle double-run differs')
        sys.exit(1)
    lines = outputs[0].decode().splitlines()
    print(f'oracle double-run byte-identical: {len(lines)} lines '
          f'({len(lines) - 1} rows + PASS)')

    expected = open(os.path.join(HERE, 'expected.txt'), 'rb').read()
    if outputs[0] != expected:
        print('FAILED oracle output != expected.txt')
        open(os.path.join(EVIDENCE, 'oracle-actual.txt'), 'wb') \
            .write(outputs[0])
        sys.exit(1)
    print('oracle output matches expected.txt')
    verdict = (f'AE11-S14-PRE oracle: {len(MODULES)} modules at '
               f'{REV[:8]}, {len(lines) - 1} rows + PASS, '
               f'double-run byte-identical, expected match\n')
    open(os.path.join(EVIDENCE, 'oracle-verdict.txt'), 'w').write(verdict)
    print(verdict.strip())

if __name__ == '__main__':
    main()
