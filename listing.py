"""Check the POP3 server log and the 1675-test Windows selection."""
import hashlib
import os
from pathlib import Path
import re

import compatible
import selection


def verify_lines():
    # Keep the timestamps in the real log. Remove only the variable prefix
    # for the content check. Each line must be present and timestamped.
    log = Path('src/b/tests/log/pop3_server.log').read_bytes()
    data = [line for line in log.splitlines() if b'328485' in line]
    pattern = rb'\d\d:\d\d:\d\d\.\d{6} (> "95 328485\[CR\]\[LF\]")'
    actual = [re.fullmatch(pattern, line) for line in data]
    if len(actual) != 1000 or not all(actual):
        raise ValueError('Unexpected LIST log')
    body = b'\n'.join(m[1] for m in actual)
    print('LIST log', len(actual), hashlib.sha256(body).hexdigest(), flush=True)


def compare(bench, profile, ref, order, mask):
    if profile == 'matched' and ref != 'run5':
        raise ValueError('Use run5 for the historical selection')
    base = Path.cwd()
    tools = base / 'tools'
    compatible.stage(base / 'packages', tools)
    if profile == 'matched':
        block = ['base', 'wait', 'both', 'list']
        if order == 'ba':
            block = ['both', 'list', 'base', 'wait']
        plans = [('msys', op, 10, selection.STANDARD + selection.FOUR, 1675)
                 for op in block + block[::-1]]
    else:
        a, b = ('base', 'list') if order == 'ab' else ('list', 'base')
        plans = []
        for tool in ['msys', 'pgit']:
            plans += [(tool, op, 1, '993', 1)
                      for op in [a, b, b, a, b, a, a, b]]
            plans += [(tool, op, 10, 'POP3', None) for op in [a, b]]
    for name in dict.fromkeys(p[0] for p in plans):
        folder = base / name
        folder.mkdir()
        os.chdir(folder)
        bench.prepare(bench.REVS[ref], profile, toolchain=(tools, name, 'vs'))
    success = True
    for i, (name, op, jobs, args, count) in enumerate(plans):
        os.chdir(base / name)
        label = f'{i:02d}-j{jobs}-{op}-{name}'
        changed = op in ('list', 'both')
        paths = [Path('src/tests') / p for p in ['ftpserver.pl', 'serverhelp.pm']]
        before = [bench.sha(p) for p in paths]
        if changed:
            bench.apply('list-log.patch')
        try:
            print('Server scripts', label, [bench.sha(p) for p in paths], flush=True)
            if not bench.run(label, 'compatible', jobs, mask, op, None,
                             tools / name / 'usr/bin/bash.exe', args, '-r'):
                success = False
            text = (bench.REPORT / (label + '.log')).read_text(encoding='utf8')
            if count and f'{count} tests out of {count} reported OK' not in text:
                success = False
            if count == 1:
                verify_lines()
        finally:
            if changed:
                bench.apply('list-log.patch', True)
            if before != [bench.sha(p) for p in paths]:
                raise ValueError('Server scripts did not round trip')
    return int(not success)
