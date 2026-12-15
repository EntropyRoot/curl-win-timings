"""Compare the observed test sets from AppVeyor builds 55082978 and 55287244."""
from pathlib import Path
import os

import compatible

# The hosted x86 configuration also enables these tests.
STANDARD = '--min=1600 !428 !1435 !1436'
FOUR = ' !1238 !1475 !250 !251'
SEVEN = FOUR + ' !993 !1273 !1523'
UNIQUE = {
    'parent': [1612, 1615, 1905],
    'run5': [209, 382, 465, 466, 547, 590, 1726, 1727, 1731, 1737, 1816, 1817,
             1878, 1924, 1925, 1926, 1949, 1988, 1991, 2111, 2120, 2155, 2194,
             2313, 2471, 2563, 2579, 2785, 3041, 3042, 3059, 3110, 3111, 3112,
             3150, 3151, 3173, 3235, 3240, 3308, 3709, 3773, 3774, 4645, 4658,
             4997, 4998, 4999, 5032, 5038],
}
COUNTS = {'common': 1629, 'four': 1675, 'seven': 1672, 'full': 1679}


def plan(profile, order):
    if profile == 'coverage':
        a, b = ('parent', 'run5') if order == 'ab' else ('run5', 'parent')
        block = [(a, 'full'), (b, 'full'), (b, 'common'), (a, 'common')]
        return block + block[::-1]
    block = ['full', 'four', 'seven'][::1 if order == 'ab' else -1]
    return [('run5', block[(i + j) % 3]) for i in range(3) for j in range(3)]


def compare(bench, profile, ref, order, mask):
    if ref != 'run5':
        raise ValueError('Select run5 to match the December comparison')
    base = Path.cwd()
    tools = base / 'tools'
    compatible.stage(base / 'packages', tools)
    items = plan(profile, order)
    for name in dict.fromkeys(name for name, _ in items):
        directory = base / name
        directory.mkdir()
        os.chdir(directory)
        # No harness patch. Only stock binaries will be used.
        bench.prepare(bench.REVS[name], profile, toolchain=(tools, 'msys', 'vs'))
    success = True
    for i, (name, group) in enumerate(items):
        os.chdir(base / name)
        label = f'{i:02d}-j10-{group}-{name}'
        extra = {'full': '', 'four': FOUR, 'seven': SEVEN,
                 'common': ''.join(f' !{v}' for v in UNIQUE[name])}
        if not bench.run(label, 'compatible', 10, mask, 'base', None,
                         tools / 'msys/usr/bin/bash.exe', STANDARD + extra[group], '-r'):
            success = False
        count = 1632 if name == 'parent' and group == 'full' else COUNTS[group]
        text = (bench.REPORT / (label + '.log')).read_text(encoding='utf8')
        if f'{count} tests out of {count} reported OK' not in text:
            print('Unexpected test count', label, count, flush=True)
            success = False
    return int(not success)
