"""Check server cleanup with the test selections from 55275754 and 55281054."""
from pathlib import Path

import compatible


def compare(bench, ref, order, mask):
    if ref not in ('dec11', 'dec12'):
        raise ValueError('Choose dec11 or dec12')
    tools = Path.cwd() / 'tools'
    compatible.stage(Path('packages'), tools)
    bench.prepare(bench.REVS[ref], 'compatible', (tools, 'msys', 'vs'))
    bench.apply('stop-trace.patch')
    source = Path('src/tests/servers.pm')
    original = bench.sha(source)
    shell = tools / 'msys/usr/bin/bash.exe'
    success = True
    for i, arm in enumerate(order * 2):
        label = f'{i:02d}-j10-' + ('stock' if arm == 'a' else 'child')
        if arm == 'b':
            bench.apply('pid-startnew.patch')
        try:
            print(label, 'servers.pm', bench.sha(source), flush=True)
            # These two tests skipped at HTTP-unix startup on 2012 R2.
            if not bench.run(label, 'compatible', 10, mask, 'base', None,
                             shell, '!1435 !1436 --min=1600', '-r'):
                success = False
            log = (bench.REPORT / (label + '.log')).read_text(encoding='utf8')
            if '1676 tests out of 1676 reported OK' not in log:
                print('Check selection', label, flush=True)
                success = False
            for n in (1238, 1273, 1475, 1523):
                if f'POST test={n} ' not in log:
                    print('Missing stop', label, n, flush=True)
                    success = False
        finally:
            if arm == 'b':
                bench.apply('pid-startnew.patch', True)
            if bench.sha(source) != original:
                raise RuntimeError('Could not restore servers.pm')
    return int(not success)
