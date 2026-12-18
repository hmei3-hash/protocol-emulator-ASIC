#!/usr/bin/env python3
"""Merge the current branch into main, but only with proof.

  land.py          push the branch, wait for every GitHub Actions run of this commit,
                   then fast-forward main. A layout run of an earlier commit of the
                   branch counts when no design file has changed since. Any failed, cancelled or missing run stops it.
  land.py status   latest runs of all branches, with the failing lines of failed ones

Needs git and an authenticated gh. Exit code 0 only if main now holds this commit.
"""
import json, re, subprocess, sys, time

REPO = 'hmei3-hash/protocol-emulator-ASIC'
DESIGN = re.compile(r'^(src/|test/|programs/|info\.yaml|ppa_budget\.json|tools/ppa\.py|\.github/workflows/gds\.yaml)')

def sh(*cmd, ok=True):
    p = subprocess.run(cmd, text=True, capture_output=True)
    if ok and p.returncode: sys.exit(f'{" ".join(cmd)}\n{p.stdout}{p.stderr}')
    return p.stdout.strip()

def runs(*args):
    return json.loads(sh('gh', 'run', 'list', '-R', REPO, '-L', '30', *args, '--json', 'databaseId,name,status,conclusion,headSha,headBranch,url'))

def failure(r):
    log = sh('gh', 'run', 'view', str(r['databaseId']), '-R', REPO, '--log-failed', ok=False)
    lines = [re.sub(r'^[^\t]*\t[^\t]*\t\S+ ', '', l) for l in log.splitlines()]
    hit = [l for l in lines if re.search(r'error|FAIL|failed|violat', l, re.I)]
    return '\n'.join('    ' + l[:200] for l in (hit or lines)[-15:])

def status():
    seen, bad = set(), 0
    for r in runs():
        if (r['headBranch'], r['name']) in seen: continue
        seen.add((r['headBranch'], r['name']))
        print(f"{r['conclusion'] or r['status']:12} {r['headBranch']:28} {r['name']:10} {r['headSha'][:7]} {r['url']}")
        if r['conclusion'] == 'failure': bad += 1; print(failure(r))
    return bad == 0

def land():
    if sh('git', 'status', '--porcelain'): sys.exit('commit your changes first')
    branch, sha = sh('git', 'branch', '--show-current'), sh('git', 'rev-parse', 'HEAD')
    if branch in ('main', ''): sys.exit('work on a branch, not on main')
    sh('git', 'fetch', '-q', 'origin')
    if sh('git', 'merge-base', 'HEAD', 'origin/main') != sh('git', 'rev-parse', 'origin/main'): sys.exit('rebase on origin/main first, then verify again')
    changed = sh('git', 'diff', '--name-only', 'origin/main', 'HEAD').splitlines()
    need = {'test'} | ({'gds'} if any(DESIGN.match(f) for f in changed) else set())
    there = sh('git', 'ls-remote', 'origin', f'refs/heads/{branch}').split()[:1]         # works without a tracking branch
    sh('git', 'push', '-q', '-u', f'--force-with-lease={branch}:{there[0] if there else ""}', 'origin', branch)
    print(f'{branch} {sha[:7]}: waiting for {", ".join(sorted(need))}', flush=True)
    begin, asked = time.time(), set()
    end = begin + 75 * 60
    while time.time() < end:
        mine = {}
        for r in runs('-c', sha): mine.setdefault(r['name'], r)
        for n in need - set(mine):                     # a green run of an earlier commit counts if no design file changed since
            for r in runs('-b', branch, '-w', f'{n}.yaml'):
                if r['conclusion'] == 'success' and r['headSha'] != sha and \
                   subprocess.run(['git', 'merge-base', '--is-ancestor', r['headSha'], sha]).returncode == 0 and \
                   not any(DESIGN.match(f) for f in sh('git', 'diff', '--name-only', r['headSha'], sha).splitlines()):
                    mine[n] = r; print(f"{n}: using {r['headSha'][:7]}, no design file changed since", flush=True); break
        for r in mine.values():
            if r['status'] == 'completed' and r['conclusion'] != 'success': sys.exit(f"{r['name']}: {r['conclusion']} {r['url']}\n{failure(r)}")
        if need <= set(mine) and all(r['status'] == 'completed' for r in mine.values()):
            sh('git', 'push', '-q', 'origin', f'{sha}:main')                  # fast-forward only
            print('landed on main: ' + ', '.join(f"{n} green" for n in sorted(mine))); return True
        for n in need - set(mine) - asked:             # GitHub skips a run if the last push touched no design file
            if time.time() - begin > 120:
                asked.add(n); print(f'{n} did not start by itself, asking for it', flush=True)
                sh('gh', 'workflow', 'run', f'{n}.yaml', '-R', REPO, '--ref', branch)
        time.sleep(30)
    sys.exit('timed out, nothing merged')

if __name__ == '__main__':
    sys.exit(0 if (status() if sys.argv[1:] == ['status'] else land()) else 1)
