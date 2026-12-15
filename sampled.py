"""Time the observers and the native waiting strategies on the same VM."""
from contextlib import contextmanager, nullcontext
from pathlib import Path
import os
import subprocess as sp
import time

import compatible
import selection


@contextmanager
def watch(dest, cwd, interval=5):
    """Keep the observer outside the benchmark job and its output stream."""
    script = Path(__file__).with_name('cpu-top.ps1')
    stop = dest.with_suffix('.stop')
    if stop.exists():
        raise FileExistsError(stop)
    cmd = ['powershell.exe', '-NoProfile', '-NonInteractive', '-File', script,
           '-Seconds', str(interval), '-StopFile', stop]
    with dest.open('xb') as log:
        proc = sp.Popen(cmd, cwd=cwd, stdout=log, stderr=sp.STDOUT)
        try:
            start = time.monotonic()
            while not dest.stat().st_size:
                if proc.poll() is not None or time.monotonic() - start > 30:
                    raise RuntimeError('Sampler failed to start')
                time.sleep(0.05)
            if not dest.read_bytes().startswith(b'CPU_BEGIN'):
                raise RuntimeError('Missing initial CPU sample')
            yield
        finally:
            stop.touch()
            status = proc.wait(timeout=30)
            stop.unlink()
    lines = dest.read_text(encoding='ascii').splitlines()
    if status or not lines[-1].startswith('CPU_END'):
        raise RuntimeError('Truncated CPU log')
    for line in lines:
        if not line.startswith(('CPU_BEGIN ', 'CPU ', 'CPU_END ')):
            raise RuntimeError('Unexpected sampler output')
        print(line, flush=True)


def compare(bench, ref, order, mask):
    if ref not in ('run5', 'dec15b'):
        raise ValueError('Use run5 or dec15b')
    base = Path.cwd()
    tools = base / 'tools'
    compatible.stage(base / 'packages', tools)
    work = base / 'msys'
    work.mkdir()
    os.chdir(work)
    bench.prepare(bench.REVS[ref], 'sampled', toolchain=(tools, 'msys', 'vs', 'sampled'))
    if len({bench.sha(Path(name + '.exe')) for name in ('stock', 'wait', 'grace')}) != 3:
        raise ValueError('Expected three server binaries')
    vc = None if ref == 'run5' else '/mingw64/bin/curl.exe'
    args = selection.STANDARD + selection.FOUR if ref == 'run5' else '--min=1600'
    block = ['plain', 'probe', 'base', 'wait', 'grace']
    if order == 'ba':
        block = block[::-1]
    success = True
    harness = [Path('src/tests') / name for name in ('runner.pm', 'processhelp.pm')]
    original = [bench.sha(p) for p in harness]
    for i, op in enumerate(block + block[::-1]):
        label = f'{i:02d}-j10-{op}-msys'
        observing = op in ('base', 'wait', 'grace')
        sample = watch(bench.REPORT / (label + '.cpu.txt'), work / 'src/b/tests')
        if op != 'plain':
            bench.apply('signal-timing.patch')
        try:
            print('Slot', label, flush=True)
            with sample if observing else nullcontext():
                ok = bench.run(label, 'compatible', 10, mask, op, vc,
                               tools / 'msys/usr/bin/bash.exe', args, '-r')
            if not ok:
                success = False
            if ref == 'run5':
                text = (bench.REPORT / (label + '.log')).read_text(encoding='utf8')
                if '1675 tests out of 1675 reported OK' not in text:
                    success = False
        finally:
            if op != 'plain':
                bench.apply('signal-timing.patch', True)
            if [bench.sha(p) for p in harness] != original:
                raise ValueError('Harness did not round trip')
    return int(not success)


def remaining(bench, ref, order, mask):
    """Trace FTP helper shutdown in the reference and seven-exclusion sets."""
    if ref != 'run5':
        raise ValueError('Use run5 to reproduce the two AppVeyor selections')
    base = Path.cwd()
    tools = base / 'tools'
    compatible.stage(base / 'packages', tools)
    work = base / 'msys'
    work.mkdir()
    os.chdir(work)
    bench.prepare(bench.REVS[ref], 'compatible', toolchain=(tools, 'msys', 'vs'))
    block = [('full', 'base'), ('seven', 'base'), ('seven', 'wait'), ('full', 'wait')]
    if order == 'ba':
        block.reverse()
    success = True
    for i, (group, op) in enumerate(block + block[::-1]):
        label = f'{i:02d}-j10-{op}-{group}'
        args = selection.STANDARD + (selection.SEVEN if group == 'seven' else '')
        print('Slot', label, flush=True)
        with watch(bench.REPORT / (label + '.cpu.txt'), work / 'src/b/tests'):
            if not bench.run(label, 'compatible', 10, mask, op, None,
                             tools / 'msys/usr/bin/bash.exe', args, '-r'):
                success = False
        count = selection.COUNTS[group]
        text = (bench.REPORT / (label + '.log')).read_text(encoding='utf8')
        if f'{count} tests out of {count} reported OK' not in text:
            print('Unexpected test count', label, count, flush=True)
            success = False
    return int(not success)
