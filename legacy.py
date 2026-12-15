"""Extract a private MSYS2 tree for the 2019 Perl measurements.

Only the files needed here are staged. No package scripts, installer, system
upgrade or edits to the installed Git. The x86_64 package checksums are also
in MXE Octave, revision c32aacd3596a0c478fb8d954a92ee00d79d21495.
"""
import hashlib
import os
from pathlib import Path
import re
import subprocess as sp
import tarfile
import urllib.request

BASE = 'https://mxe-pkg-src.octave.org/'
LIST = Path(__file__).with_name('legacy.txt')


def fetch(name, digest, cache):
    if not re.fullmatch(r'[a-z0-9._-]+-x86_64\.pkg\.tar\.xz', name):
        raise ValueError(name)
    path = cache / name
    if not path.exists():
        with urllib.request.urlopen(BASE + name, timeout=120) as response:
            body = response.read()
        if hashlib.sha256(body).hexdigest() != digest:
            raise ValueError(name)
        path.write_bytes(body)
    if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError(name)
    print('Verified', name, digest, flush=True)
    return path


def stage(cache, root):
    cache.mkdir(exist_ok=True)
    root = root.resolve()
    root.mkdir()
    (root / 'tmp').mkdir()
    for line in LIST.read_text().splitlines():
        digest, name = line.split()
        path = fetch(name, digest, cache)
        with tarfile.open(path) as tar:
            for item in tar:
                if not item.isreg():
                    continue
                if not item.name.startswith(('usr/bin/', 'usr/share/perl5/',
                                             'usr/lib/perl5/')):
                    continue
                target = (root / item.name).resolve()
                if not target.is_relative_to(root) or ':' in item.name:
                    raise ValueError(item.name)
                target.parent.mkdir(exist_ok=True, parents=True)
                with target.open('xb') as f:
                    f.write(tar.extractfile(item).read())
    return verify(root)


def verify(root):
    folder = root.resolve() / 'usr/bin'
    for name in ['msys-2.0.dll', 'msys-perl5_30.dll', 'perl.exe', 'bash.exe']:
        print(name, hashlib.sha256((folder / name).read_bytes()).hexdigest(),
              flush=True)
    env = os.environ.copy()
    env['PATH'] = str(folder) + os.pathsep + env['PATH']
    env['MSYSTEM'] = 'MSYS'
    cmd = ['--noprofile', '--norc', '-c',
           'export PATH="/usr/bin:$PATH"; uname -srv; '
           'perl -MTime::HiRes -MIO::Socket -MDigest::MD5 -V:version -V:osname']
    log = sp.check_output([folder / 'bash.exe', *cmd], env=env, text=True)
    print(log, flush=True)
    if '3.0.7-338.x86_64 2019-07-11 10:58 UTC' not in log or '5.30.0' not in log:
        raise RuntimeError('Unexpected interpreter or runtime')
    return folder / 'bash.exe'


if __name__ == '__main__':
    stage(Path('legacy-packages'), Path('legacy'))
