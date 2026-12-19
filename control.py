"""Print a small copy of the timing data. Keep ETLs and paths off the log."""
import csv
import hashlib
import json
import pathlib
import re
import sys

prefix = pathlib.Path(sys.argv[1])
def read(ext):
    return prefix.with_suffix('.' + ext).read_text(encoding='utf-8', errors='replace')

def table(ext):
    return list(csv.DictReader(read(ext).splitlines()))

s = read('txt')
procs = table('csv')
perf = table('cpu') if prefix.with_suffix('.cpu').exists() else []
last = max(float(p['end_s']) for p in procs if p['name'].lower() in ('curl.exe', 'libtests.exe'))
tls = [float(p['end_s']) - last for p in procs if p['name'].lower() == 'tstunnel.exe'
       and float(p['start_s']) < last < float(p['end_s'])]
ids = sorted(set(map(int, re.findall(r'^test +(\d+) \[', s, re.M))))
stages = s.split('time per test (full)...')
post = {int(i): float(t) for t, i in re.findall(r'^(-?\d+\.\d+) +(\d+) *$', stages[4], re.M)} if len(stages) == 7 else {}
data = dict(label=prefix.name, n=len(ids), ids=hashlib.sha256(','.join(map(str, ids)).encode()).hexdigest(),
            retries=len(re.findall(r'^RETRIED', s, re.M)), client=last, tunnels=len(tls),
            late=sum(t > 5 for t in tls), final=max(tls, default=None),
            post=[post.get(303), post.get(1561)], samples=len(perf))
for ext in ['reference', 'begin', 'end', 'scans', 'tail']:
    if prefix.with_suffix('.' + ext + '.json').exists():
        data[ext] = json.loads(read(ext + '.json'))

if not perf:
    print('MEASURE ' + json.dumps(data, separators=(',', ':')))
    sys.exit(0)

def at(t):
    return min(perf, key=lambda r: abs(float(r['after_s']) - t))

def delta(a, b):
    row = dict(start=float(a['after_s']), end=float(b['after_s']))
    valid = int(a['pid']) > 0 and a['pid'] == b['pid']
    for field in ['cpu', 'read_bytes', 'write_bytes', 'idle', 'kernel', 'user']:
        x, y = int(a[field]), int(b[field])
        if x >= 0 and y >= x and (valid or field in ['idle', 'kernel', 'user']):
            row[field] = y - x
    return row

data['bad'] = sum(int(row['pid']) < 1 or row['pid'] != perf[0]['pid'] or int(row['cpu']) < 0 for row in perf)
data['total'] = delta(perf[0], perf[-1])
data['during'] = delta(perf[0], at(last))
data['first5'] = delta(at(last), at(last + 5))
data['stop'] = delta(at(last), perf[-1])
if tls:
    data['wait'] = delta(at(last), at(last + max(tls)))
print('MEASURE ' + json.dumps(data, separators=(',', ':')))
