"""Signal a newly forked child with idle native curl test helpers alongside it."""
from contextlib import contextmanager
import csv
import ctypes as c
from ctypes import wintypes as w
import hashlib
import os
from pathlib import Path
import shutil
import subprocess as sp
import time
import urllib.request

URL = ('https://github.com/git-for-windows/git/releases/download/'
       'v2.23.0.windows.1/PortableGit-2.23.0-64-bit.7z.exe')
DIGEST = '501d8be861ebb8694df3f47f1f673996b1d1672e12559d4a07fae7a2eca3afc7'
K = c.WinDLL('kernel32', use_last_error=True)
K.GetCurrentProcess.restype = w.HANDLE
K.SetProcessAffinityMask.argtypes = [w.HANDLE, c.c_size_t]
K.GetProcessTimes.argtypes = [w.HANDLE] + [c.POINTER(c.c_uint64)] * 4


def old_perl():
    # Extract the Unix tools and Perl modules only. No installer or old Git.
    archive = Path('portable.7z')
    with urllib.request.urlopen(URL, timeout=90) as f, archive.open('xb') as out:
        shutil.copyfileobj(f, out)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != DIGEST:
        raise ValueError('Unexpected archive digest')
    sp.run(['7z.exe', 'x', archive, '-o2019', r'usr\*', r'etc\package-versions.txt'],
           check=True)
    return Path('2019/usr/bin/perl.exe').resolve()


def cpu(p):
    times = [c.c_uint64() for _ in range(4)]
    if not K.GetProcessTimes(int(p._handle), *(c.byref(t) for t in times)):
        raise c.WinError(c.get_last_error())
    return (times[2].value + times[3].value) / 1e7


def ping(p):
    start = time.perf_counter()
    p.stdin.write(b'PING\n')
    p.stdin.flush()
    if p.stdout.read(5) != b'PONG\n':
        raise RuntimeError('bad reply')
    return time.perf_counter() - start


@contextmanager
def filters(binary, n, name):
    d = Path(name)
    d.mkdir()
    children = []
    try:
        for i in range(n):
            p = sp.Popen([Path(binary).resolve(), 'sockfilt', '--ipv4',
                          '--port', '0', '--pidfile', f'{i}.pid',
                          '--portfile', f'{i}.port', '--logfile', f'{i}.log'],
                         stdin=sp.PIPE, stdout=sp.PIPE, cwd=d)
            children.append(p)
            ping(p)
        yield children
    finally:
        for p in children:
            if p.poll() is None:
                p.stdin.write(b'QUIT\n')
                p.stdin.flush()
        for p in children:
            if p.wait(timeout=15):
                raise RuntimeError('server failed')
            p.stdout.close()
            p.stdin.close()


def measure(cmd):
    with sp.Popen(cmd, stdin=sp.PIPE, stdout=sp.PIPE) as p:
        if p.stdout.readline().strip() != b'ready':
            raise RuntimeError('failed to start probe')
        t = time.perf_counter()
        p.stdin.write(b'\n')
        p.stdin.flush()
        result = p.stdout.readline().split()
        outer = time.perf_counter() - t
        p.stdin.write(b'\n')
        p.stdin.flush()
        if p.wait(timeout=35) or len(result) != 3 or result[::2] != [b'done', b'1']:
            raise RuntimeError((cmd, result))
        line = p.stdout.readline().split()
        status = None
        if len(cmd) > 2:
            if len(line) != 2 or line[0] != b'reaped':
                raise RuntimeError('missing exit status')
            status = int(line[1])
        return float(result[1]), outer, status


def compare(report, git, root, mask, reverse, legacy=None):
    perl = {'new': git / 'usr/bin/perl.exe', '2019': legacy or old_perl()}
    shutil.copyfile(root / 'signalprobe.pl', 'signalprobe.pl')
    for name, exe in perl.items():
        print(name, flush=True)
        sp.run([exe, '-V:version', '-V:osname'], check=True)
        sp.run([exe.with_name('uname.exe'), '-srv'], check=True)
        print(hashlib.sha256(exe.with_name('msys-2.0.dll').read_bytes()).hexdigest())
    os.environ['PATH'] = str(Path('src/b/lib').resolve()) + os.pathsep + os.environ['PATH']
    arms = [('stock', 0), ('stock', 1), ('wait', 1), ('stock', 10), ('wait', 10)]
    cases = [('native', '10000', [str(Path('yieldprobe.exe').resolve()), '10000'])]
    for op in ('native-term', 'perl-term', 'native-zero', 'native-kill'):
        for name, exe in perl.items():
            cases.append((name, op, [exe, 'signalprobe.pl', op, './yieldprobe.exe']))
    with (report / 'signals.csv').open('x', newline='') as f:
        for affinity in dict.fromkeys([1, int(mask)]):
            if not affinity or not K.SetProcessAffinityMask(K.GetCurrentProcess(), affinity):
                raise ValueError('Use a non-zero affinity')
            for rnd in range(4):
                step = -1 if (rnd + int(reverse)) % 2 else 1
                for binary, count in arms[::step]:
                    label = f'{affinity}-{rnd}-{binary}-{count}'
                    with filters(binary + '.exe', count, label) as procs:
                        time.sleep(0.1)
                        used = sum(cpu(p) for p in procs)
                        start = time.perf_counter()
                        time.sleep(0.75)
                        interval = time.perf_counter() - start
                        load = (sum(cpu(p) for p in procs) - used) / interval
                        pong = ping(procs[0]) if procs else None
                        values = {}
                        for name, op, cmd in cases[::step]:
                            start = time.perf_counter()
                            dt, outer, status = measure(cmd)
                            life = time.perf_counter() - start
                            if any(p.poll() is not None for p in procs):
                                raise RuntimeError('helper exited')
                            valid = status != (23 << 8) and life < 20
                            row = dict(mask=affinity, block=rnd, binary=binary,
                                       count=count, runtime=name, operation=op,
                                       elapsed=dt, outer=outer, cores=load, ping=pong,
                                       status=status, whole=life, valid=int(valid))
                            if not f.tell():
                                writer = csv.DictWriter(f, fieldnames=list(row))
                                writer.writeheader()
                            writer.writerow(row)
                            f.flush()
                            if not valid:
                                print('Child timeout', label, name, op, status, life, flush=True)
                            if op in ('native-term', '10000'):
                                values[name] = round(dt * 1000, 4) if valid else None
                        print('ms', label, values, 'cores', round(load, 4), flush=True)
