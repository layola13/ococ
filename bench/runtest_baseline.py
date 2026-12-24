#!/usr/bin/env python3
"""dune runtest with a known-failure baseline.

Full runtest has ~94 pre-existing failures (since 0.1.185 era),
so the test workflow was permanently red and new regressions
were invisible. This wrapper runs the full suite, parses which
test executables failed, and exits 1 only for failures NOT in
bench/runtest-known-failures.txt (or if no tests ran at all,
e.g. a build break). Known failures are printed, not hidden.
"""
import re, subprocess, sys, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
known = set()
with open(os.path.join(ROOT, 'bench/runtest-known-failures.txt')) as f:
    for line in f:
        line = line.strip()
        if line and not line.startswith('#'):
            known.add(line)

proc = subprocess.Popen(['dune', 'runtest'], cwd=ROOT,
                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                        text=True, errors='replace')
cur = None
ran = set()
failed = []
for line in proc.stdout:
    sys.stdout.write(line)
    m = re.search(r'\./(test_\w+)\.exe\)', line)
    if m:
        cur = m.group(1)
        ran.add(cur)
    if cur and ('Fatal error' in line or re.search(r'\bFAIL\b', line)):
        if cur not in failed:
            failed.append(cur)
proc.wait()

print(f'\nruntest-baseline: ran={len(ran)} failed={len(failed)} '
      f'known={len([f for f in failed if f in known])}')
new = [f for f in failed if f not in known]
fixed = sorted(known - set(failed))
if fixed:
    print('now passing (remove from baseline):', ', '.join(fixed))
if not ran:
    print('runtest-baseline: NO TESTS RAN (build break?)')
    sys.exit(1)
if new:
    print('NEW FAILURES:', ', '.join(sorted(new)))
    sys.exit(1)
print('runtest-baseline: no new failures')
