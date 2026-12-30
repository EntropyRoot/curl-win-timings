"""Follow the suite from outside MSYS. Log only named milestones and numeric fields."""
from pathlib import Path
import collections
import ctypes as C
from ctypes import wintypes as W
import os
import queue
import re
import subprocess
import sys
import threading
import time

import metrics
from native_exits import Exits


class Process(C.Structure):
    _fields_ = [('size', W.DWORD), ('usage', W.DWORD), ('pid', W.DWORD),
                ('heap', C.c_size_t), ('module', W.DWORD), ('threads', W.DWORD),
                ('parent', W.DWORD), ('priority', W.LONG), ('flags', W.DWORD),
                ('name', W.WCHAR * 260)]


def children(pid):
    k = C.WinDLL('kernel32', use_last_error=True)
    k.CreateToolhelp32Snapshot.restype = W.HANDLE
    snap = W.HANDLE(k.CreateToolhelp32Snapshot(2, 0))
    p = Process()
    p.size = C.sizeof(p)
    found = {}
    try:
        ok = k.Process32FirstW(snap, C.byref(p))
        while ok:
            found[p.pid] = (p.parent, p.name, p.threads)
            ok = k.Process32NextW(snap, C.byref(p))
    finally:
        k.CloseHandle(snap)
    selected = {pid}
    while True:
        more = {n for n, (pp, _, _) in found.items() if pp in selected} - selected
        if not more:
            break
        selected.update(more)
    return {n: found[n] for n in sorted(selected) if n in found}


def readlines(pipe, channel, q):
    try:
        for line in iter(pipe.readline, b''):
            q.put((channel, line.decode('utf-8', 'replace').rstrip()))
    finally:
        q.put((channel, None))


def main():
    arm = Path.cwd().name
    path = Path('..', 'results', arm + '.txt')
    q = queue.Queue()
    with path.open('w', encoding='utf-8', buffering=1) as log:
        begin = time.monotonic()

        def report(text, show=True):
            text = f'{arm} {time.monotonic()-begin:8.3f} {text}'
            print(text, file=log)
            if show:
                print(text, flush=True)

        report('begin ' + os.environ.get('TOOLCHAIN', 'local'))
        report(metrics.session() + ' ' + metrics.counters() + ' win32k243=' + metrics.heap_warning())
        try:
            native = Exits(q)
        except OSError as exc:
            native = None
            report('observer unavailable ' + str(exc.winerror))
        anomalies = collections.Counter()
        probes = None

        def sample():
            if native:
                report(native.state())
            report(metrics.counters() + ' win32k243=' + metrics.heap_warning())

        def trigger():
            nonlocal probes
            if probes is None:
                probes = threading.Thread(target=metrics.probes, args=(q,), daemon=True)
                probes.start()
                sample()
        p = subprocess.Popen(sys.argv[1:], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        for label, stream in [('out', p.stdout), ('err', p.stderr)]:
            threading.Thread(target=readlines, args=(stream, label, q), daemon=True).start()
        openstreams = 2
        progress = last = begin
        active, stages = {}, {}
        unique = collections.Counter()
        total = 0
        count = 0
        phase = 'start'
        rc = None
        exited = None
        previous = ''
        while True:
            now = time.monotonic()
            if rc is None:
                rc = p.poll()
                if rc is not None:
                    exited = now
                    report(f'cmake exit={rc} streams={openstreams}')
            if rc is not None and not openstreams and now - exited > 0.3 and q.empty():
                break
            if (exited is not None and now - exited > 45) or now - begin > 500:
                report(f'deadline cmake={rc} open={openstreams} active={active} last={stages}')
                return 124
            if now - last >= (1 if phase == 'stop' else 5 if now - progress > 16 or count > 1800 else 20):
                last = now
                report(f'status phase={phase} completed={count}/{total} idle={now-progress:.2f} active={active} cmake={rc}')
                sample()
                if now - progress > 14 or phase == 'stop':
                    procs = children(p.pid)
                    report(f'last worker events {stages}')
                    report('descendants ' + str(collections.Counter(v[1] for v in procs.values())))
                    report('pid -> parent, image, threads ' + str(procs), False)
            try:
                channel, line = q.get(timeout=0.25)
            except queue.Empty:
                continue
            if channel == 'diagnostic':
                report(line)
                continue
            if channel == 'native':
                stamp, pid, name, code = line.split()
                val = int(code, 16)
                exceptional = val >= 0x80000000 or val == 127
                if exceptional:
                    anomalies[(name, code)] += 1
                seen = anomalies[(name, code)]
                show = exceptional and (seen <= 3 or seen % 25 == 0)
                report('native ' + line + (' x' + str(seen) if show else ''), show)
                if (val in (0xc0000142, 0xc0000135) or
                        (val >= 0x80000000 and name in ('curl.exe', 'libtests.exe', 'units.exe'))):
                    trigger()
                continue
            if line is None:
                openstreams -= 1
                report(f'eof {channel}')
                continue
            match = re.search(r'CIP \d+\.\d+ (\d+) ([a-z-]+)(.*)', line)
            if match:
                rid, event, args = match.groups()
                fields = args.split()
                if not all(re.fullmatch(r'[-_./a-zA-Z0-9]+', part) for part in fields):
                    report('skipped malformed event')
                    continue
                show = event in {'controller', 'runner', 'end-loop', 'get-stop', 'got-stop',
                                 'stop-enter', 'stop-leave', 'remaining', 'close', 'shutdown', 'results'}
                if event == 'wire':
                    if fields[-1] == '127':
                        anomalies['wire127'] += 1
                        trigger()
                    show = fields[0] in ('2643', '3105', '4999') or anomalies['wire127'] <= 4
                elif event == 'taskinfo':
                    show = True
                elif event == 'controller':
                    phase = 'tests'
                    total = int(fields[-1])
                elif event in ('dispatch', 'run') and len(fields) >= 2:
                    active[fields[0]] = event + ':' + fields[1]
                elif event == 'complete' and len(fields) >= 3:
                    count += 1
                    progress = now
                    active.pop(fields[0], None)
                    unique[fields[2]] += 1
                    if fields[2] == '1':
                        trigger()
                    show = (fields[1] in ('2643', '3555', '5026', '4999', '3105') or
                            (fields[2] == '1' and unique['1'] <= 6))
                elif event == 'end-loop':
                    active.clear()
                    phase = 'stop'
                    progress = now
                elif event == 'results':
                    phase = 'summary'
                    progress = now
                if phase == 'stop':
                    stages[rid] = event + args
                report(match[0], show)
                if event == 'end-loop':
                    sample()
                    last = now
                continue
            if line.startswith(('TESTDONE:', '* Jobs:', '* Seed:', '* System:', '* Perl:',
                                '* Args:', 'TESTFAIL:', 'FAIL: ', 'runtests.pl internal state:',
                                'Hmmm, the tests', 'waiting for ', 'pidwait:', 'Runner ',
                                'CMake Error', 'ninja: error', 'ninja: build stopped',
                                'syntax error', 'Undefined subroutine', 'Can\'t locate ',
                                ' 2643:', ' 5026:', ' 3555:')):
                report(channel + ' ' + line[:300])
            if channel == 'out':
                if re.match(r'test (2643|3555|5026) ', line):
                    report(line)
                if re.match(r'test (2643|3555|5026) ', previous) and ' OK (' in line:
                    report(line)
                previous = line
        sample()
        report('anomalies ' + str(dict(anomalies)))
        report(f'end completed={count}/{total} results={dict(unique)} exit={rc}')
        return rc


if __name__ == '__main__':
    sys.exit(main())
