"""Build once, run the same curl tests in different orders on one Windows VM."""
import csv
import hashlib
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess as sp
import sys
import tempfile

ROOT = Path(__file__).resolve().parent
GIT = Path(r'C:\Program Files\Git')
BASH = GIT / 'bin/bash.exe'
REPORT = ROOT / 'results'
REVS = {
    'dec11': 'b143f7bf8a19793296e713e00043aedeb5b7f426',
    'dec12': '46edc80265b2be1f67610ac790005a8df630cb0a',
    'parent': '9ff6b22f58d96c69607faf100070fe20edd254bb',
    'run5': 'cbc912377dd492af7944a213e386b2bfc3c34ee5',
    'dec15': 'ad5684184e024b519e909dd9e89ca44505b10389',
    'dec15b': '3968b286e4994f682c0d51436775f778b4814e51',
}
STOPS = '1 29 1086 1238 1273 1475 1523 2330'
FOCUS = '--min=1600 !1238 !1475 !250 !251'


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def verification_client():
    # The Git runtime mounts its own bin directories. They work even when
    # Windows has no 8.3 name for the installation directory.
    for path in sorted(GIT.glob('*/bin/curl.exe')):
        vc = sp.check_output([GIT / 'usr/bin/cygpath.exe', '-u', path],
                             text=True).strip()
        if ' ' not in vc and vc.startswith('/'):
            sp.run([BASH, '--noprofile', '--norc', '-c', '"$1" -V',
                    'verify', vc], check=True)
            print('Verification client', vc, sha(path), flush=True)
            return vc
    raise RuntimeError('Cannot locate Git for Windows curl')


def apply(patch, reverse=False):
    cmd = ['git', 'apply'] + (['-R'] if reverse else [])
    sp.run([*cmd, '--check', ROOT / patch], cwd='src', check=True)
    sp.run([*cmd, ROOT / patch], cwd='src', check=True)


def prepare(rev, profile, toolchain=None):
    sp.run(['git', 'init', '--bare', 'curl.git'], check=True)
    git = ['git', '-C', 'curl.git']
    sp.run([*git, 'fetch', '--no-tags', '--depth=1',
            'https://github.com/curl/curl.git', rev], check=True)
    if sp.check_output([*git, 'rev-parse', 'FETCH_HEAD'], text=True).strip() != rev:
        raise RuntimeError('Unexpected commit')
    Path('src').mkdir()
    with sp.Popen([*git, 'archive', rev], stdout=sp.PIPE) as p:
        sp.run(['tar', '-xf', '-', '-C', 'src'], stdin=p.stdout, check=True)
        if p.wait():
            raise RuntimeError('git archive failed')
    if profile == 'stops':
        apply('runner-timing.patch')
    if profile in ('cohort', 'runtime', 'compatible'):
        apply('signal-timing.patch')
    patch = {'suite': 'sockfilt.patch', 'pipe': 'idle-wait.patch',
             'pipe-vc': 'idle-wait.patch', 'cohort': 'idle-wait.patch',
             'signals': 'idle-wait.patch', 'runtime': 'idle-wait.patch',
             'affinity': 'idle-wait.patch'}.get(profile)
    args = [str(ROOT / 'build.cmd'), profile]
    if patch:
        args.append(patch)
    if toolchain:
        from compatible import build
        build(*toolchain)
    else:
        sp.run(args, check=True)
    if (patch or toolchain) and sha(Path('stock.exe')) == sha(Path('wait.exe')):
        raise RuntimeError('Expected different server binaries')


def python_shim(bash):
    # The two mount tables use different drive prefixes.
    convert = bash.with_name('cygpath.exe')
    if not convert.is_file():
        convert = bash.parent.parent / 'usr/bin/cygpath.exe'
    interp = sp.check_output([convert, '-u', sys.executable], text=True).strip()
    Path('shim').mkdir(exist_ok=True)
    with open('shim/python3', 'w', newline='\n') as f:
        f.write('#!/bin/sh\nexec ' + shlex.quote(interp) + ' "$@"\n')


def redact(s):
    # Different workers can write process diagnostics concurrently. Discard
    # everything from the first heading to the last matching terminator.
    start = 'Task info (via tasklist)'
    end = 'taskkill disabled via CURL_TEST_NO_TASKKILL.\n'
    depth = pos = 0
    keep = []
    for m in re.finditer(re.escape(start) + '|' + re.escape(end), s):
        if not depth:
            keep.append(s[pos:m.start()])
        depth += 1 if m[0] == start else -1
        if depth < 0:
            raise RuntimeError('Unmatched process diagnostic')
        pos = m.end()
    if depth:
        raise RuntimeError('Truncated process diagnostic')
    keep.append(s[pos:])
    result = ''.join(keep)
    if 'before taskkill:' in result or 'CommandLine' in result:
        raise RuntimeError('Incomplete process diagnostic')
    return result


def run(label, profile, jobs, mask, op, vc, bash=BASH, extra=None, report='-rf'):
    b = Path('src/b')
    cfg = 'Release' if profile == 'compatible' else ''
    server = b / 'tests/server' / cfg / 'servers.exe'
    if profile in ('suite', 'pipe', 'pipe-vc', 'cohort', 'runtime', 'affinity', 'compatible'):
        exe = 'wait.exe' if op in ('both', 'wait') else 'stock.exe'
        shutil.copyfile('grace.exe' if op == 'grace' else exe, server)
    args = ['-a', '-p', '~flaky', '~timing-dependent', report, '--retry=5',
            f'-j{jobs}', '--seed=258975', '--buildinfo', '!1119', '!1167']
    selection = {'stops': STOPS, 'focus': FOCUS}.get(profile, '--min=1600')
    args.extend((extra or selection).split())
    if profile == 'cohort':
        args.extend((ROOT / 'cohort.txt').read_text().split())
    if vc:
        args.extend(['-vc', vc])
    env = os.environ.copy()
    env['CURL_TEST_NO_TASKKILL'] = '1'
    if bash.name == 'bash.exe' and bash.parent.parent.name == 'usr':
        env['MSYSTEM'] = 'MSYS'
    env['PATH'] = str(Path('shim').resolve()) + os.pathsep + env['PATH']
    for key in ['APPVEYOR_API_URL', 'CURL_DIRSUFFIX', 'CURL_TEST_MIN']:
        env.pop(key, None)
    if cfg:
        env['CURL_DIRSUFFIX'] = cfg
    python_shim(bash)
    sp.run([bash, '--noprofile', '--norc', '-c',
            'export PATH="/usr/bin:$PATH"; python3 --version'], env=env, check=True)
    libdir = '$PWD/../lib' + ('/' + cfg if cfg else '')
    cmd = [str(Path('jobwatch.exe').resolve()), mask, str(REPORT / (label + '.csv')),
           str(bash), '--noprofile', '--norc', '-c',
           f'export PATH="{libdir}:/usr/bin:$PATH"; time perl ../../tests/runtests.pl "$@"',
           'test', *args]
    header = f'RUN {label} {" ".join(args)}\n'
    for binary in [server, b / 'lib' / cfg / 'libcurl.dll', b / 'src' / cfg / 'curl.exe',
                   Path('src/tests/processhelp.pm')]:
        header += f'{binary.name} {sha(binary)}\n'
    print(header, flush=True)
    p = sp.run(cmd, cwd=b / 'tests', env=env, timeout=3650,
               stdout=sp.PIPE, stderr=sp.STDOUT)
    s = p.stdout.decode('utf8', errors='replace').replace('\r', '')
    s = redact(s)
    (REPORT / (label + '.log')).write_text(header + s, encoding='utf8')
    for line in s.splitlines():
        if line.startswith(('TESTDONE:', 'TESTFAIL:', 'Spent ', 'POST ', 'JOBWATCH ', 'real\t')):
            print(line, flush=True)
    with (REPORT / (label + '.csv')).open(newline='') as f:
        n = sum(r['name'].lower() == 'tasklist.exe' for r in csv.DictReader(f))
    print('TASKLIST', n, flush=True)
    return (p.returncode == 0 and ' active=0 ' in s and 'SKIPPED: failed starting' not in s and
            ('8 tests out of 8 reported OK' in s if profile == 'stops' else
             'reported OK: 100%' in s))


def cohort(ref, order, mask, bash=BASH):
    if ref == 'parent':
        raise ValueError('Choose a revision to compare with parent')
    base = Path.cwd()
    for name in ('parent', ref):
        directory = base / name
        directory.mkdir()
        os.chdir(directory)
        print('Building', name, REVS[name], flush=True)
        prepare(REVS[name], 'cohort')
    # Each combination appears twice at positions equidistant from the centre.
    # Reverse both load order and the first revision for the second job.
    a, b = ('parent', ref) if order == 'ab' else (ref, 'parent')
    x, y = ('base', 'wait') if order == 'ab' else ('wait', 'base')
    block = [(a, x), (b, y), (b, x), (a, y)]
    success = True
    for i, (name, op) in enumerate(block + block[::-1]):
        os.chdir(base / name)
        if not run(f'{i:02d}-j10-{op}-{name}', 'cohort', 10, mask, op, None, bash):
            success = False
    return int(not success)


def runtime(order, mask):
    from runtimes import stage
    select = stage(Path('gfw'), GIT)
    first, second = ('old', 'new') if order == 'ab' else ('new', 'old')
    block = [(first, 'base'), (second, 'base'), (second, 'wait'), (first, 'wait')]
    success = True
    for i, (version, op) in enumerate(block + block[::-1]):
        with select(version) as root:
            label = f'{i:02d}-j10-{op}-{version}'
            if not run(label, 'runtime', 10, mask, op, None, root / 'bin/bash.exe'):
                success = False
    return int(not success)


def affinity(order, vc):
    import ctypes as c
    from ctypes import wintypes as w

    class Relation(c.Structure):
        _fields_ = [('mask', c.c_size_t), ('relation', c.c_int),
                    ('u', c.c_uint64 * 2)]

    info = c.windll.kernel32.GetLogicalProcessorInformation
    size = w.DWORD()
    info(None, c.byref(size))
    rows = (Relation * (size.value // c.sizeof(Relation)))()
    if not info(c.byref(rows), c.byref(size)):
        raise c.WinError()
    print('Core masks', [r.mask for r in rows if r.relation == 0], flush=True)
    a, b = ('base', 'wait') if order == 'ab' else ('wait', 'base')
    block = [('3', a), ('3', b), ('5', b), ('5', a), ('0', a), ('0', b)]
    success = True
    for i, (mask, op) in enumerate(block + block[::-1]):
        label = f'{i:02d}-j10-{op}-{mask}'
        if not run(label, 'affinity', 10, mask, op, vc):
            success = False
    return int(not success)


def main(profile, ref, order, mask):
    if mask not in ('0', '3', '5') or order not in ('ab', 'ba'):
        raise ValueError('Invalid parameters')
    REPORT.mkdir()
    os.chdir(tempfile.mkdtemp(prefix='ct-'))
    print(profile, REVS[ref], order, mask, flush=True)
    if profile == 'shutdown':
        from shutdown import compare
        return compare(sys.modules[__name__], ref, order, mask)
    if profile == 'remaining':
        from sampled import remaining
        return remaining(sys.modules[__name__], ref, order, mask)
    if profile == 'sampled':
        from sampled import compare
        return compare(sys.modules[__name__], ref, order, mask)
    if profile in ('pop3', 'matched'):
        from listing import compare
        return compare(sys.modules[__name__], profile, ref, order, mask)
    if profile in ('coverage', 'omissions'):
        from selection import compare
        return compare(sys.modules[__name__], profile, ref, order, mask)
    if profile == 'compatible':
        from compatible import compare
        return compare(sys.modules[__name__], ref, order, mask)
    if profile.startswith('legacy'):
        from legacy import stage
        bash = stage(Path('packages'), Path('msys'))
        if profile == 'legacy-cohort':
            return cohort(ref, order, mask, bash)
        if profile == 'legacy-signals':
            from signals import compare
            prepare(REVS[ref], 'signals')
            compare(REPORT, GIT, ROOT, mask, order == 'ba', bash.with_name('perl.exe'))
            return 0
        prepare(REVS[ref], 'runtime')
        a, b = ('base', 'wait') if order == 'ab' else ('wait', 'base')
        failed = False
        for i, op in enumerate((a, b, b, a)):
            extra = FOCUS if ref == 'run5' else None
            label = f'{i:02d}-j10-{op}'
            if not run(label, 'runtime', 10, mask, op, None, bash, extra):
                failed = True
        return int(failed)
    if profile == 'cohort':
        return cohort(ref, order, mask)
    vc = verification_client() if profile in ('pipe-vc', 'affinity') else None
    prepare(REVS[ref], profile)
    if profile == 'signals':
        from signals import compare
        compare(REPORT, GIT, ROOT, mask, order == 'ba')
        return 0
    if profile == 'runtime':
        return runtime(order, mask)
    if profile == 'affinity':
        return affinity(order, vc)
    if profile == 'stops':
        plan = [(n, op) for n in (10, 1) for op in ['base', 'alias', 'alias', 'base'] * 2]
    elif profile == 'focus':
        plan = [(10, op) for op in ['base', 'alias', 'alias', 'base']]
    elif profile == 'suite':
        plan = [(10, op) for op in ['base', 'alias', 'both', 'wait']]
    elif profile in ('pipe', 'pipe-vc'):
        order8 = ['base', 'wait', 'wait', 'base', 'wait', 'base', 'base', 'wait']
        plan = [(10, op) for op in order8]
    else:
        raise ValueError(profile)
    if order == 'ba':
        swap = {'base': 'alias', 'alias': 'base', 'both': 'wait', 'wait': 'both'}
        if profile in ('pipe', 'pipe-vc'):
            swap = {'base': 'wait', 'wait': 'base'}
        plan = [(n, swap[op]) for n, op in plan]
    source = Path('src/tests/processhelp.pm')
    baseline = sha(source)
    success = True
    for i, (n, op) in enumerate(plan):
        alias = op in ('alias', 'both')
        if alias:
            apply('pid-alias.patch')
        try:
            if not run(f'{i:02d}-j{n}-{op}', profile, n, mask, op, vc):
                success = False
        finally:
            if alias:
                apply('pid-alias.patch', True)
            if sha(source) != baseline:
                raise RuntimeError('processhelp.pm did not round trip')
    return int(not success)


if __name__ == '__main__':
    sys.exit(main(*sys.argv[1:]))
