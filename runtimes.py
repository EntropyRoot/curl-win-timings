"""Stage a matched MSYS comparison in a fresh temporary directory."""
from contextlib import contextmanager
import hashlib
from pathlib import Path
import shutil
import subprocess as sp
import urllib.request

DIST = 'https://github.com/git-for-windows/git/releases/download/'
OLD = ('v2.54.0.windows.1/PortableGit-2.54.0-64-bit.7z.exe',
       'bea006a6cc69673f27b1647e84ab3a68e912fbc175ab6320c5987e012897f311')
NEW = ('v2.56.1.windows.2/PortableGit-2.56.1.2-64-bit.7z.exe',
       '61c3b2828a05e801c8b0f70abfd6df3d8af8c25dfd117d96aadb28f6f326f391')
RUNTIME = Path('usr/bin/msys-2.0.dll')
HASH = {'old': '13f0b0dc94588766ecfa1867f1a00061508ba1dc62f5b8e858ac59f01e358aa0',
        'new': 'a0cd88f95779f6729dbc01414d8aefdb56f7ebcbdcd045986909f9b968efcfe1'}


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def package(pair, cache):
    url, sha = pair
    path = cache / url.split('/')[1]
    if not path.is_file():
        with urllib.request.urlopen(DIST + url, timeout=120) as f, path.open('xb') as out:
            shutil.copyfileobj(f, out)
    if digest(path) != sha:
        raise RuntimeError('Archive digest mismatch')
    return path


def extract(path, out, *members):
    out.mkdir()
    exe = shutil.which('7z.exe') or r'C:\Program Files\7-Zip\7z.exe'
    sp.run([exe, 'x', path, '-o' + str(out), *members], check=True)


def stage(cache, installed):
    # Work only in a new directory. Both variants use precisely the same
    # shell, Perl, paths and modules. The newer DLL has the same MSYS ABI.
    cache = Path(cache).resolve()
    cache.mkdir(exist_ok=True)
    target = cache / 'fixed'
    extract(package(OLD, cache), target, r'usr\*', r'etc\*', r'bin\*', r'mingw64\bin\*')
    path = target / RUNTIME
    if digest(path) != HASH['old']:
        raise RuntimeError('Unexpected 3.6.7 DLL')
    new = installed / RUNTIME
    if not new.is_file() or digest(new) != HASH['new']:
        extract(package(NEW, cache), cache / 'new', str(RUNTIME))
        new = cache / 'new' / RUNTIME
    if digest(new) != HASH['new']:
        raise RuntimeError('Unexpected 3.6.12 DLL')
    blobs = {'old': path.read_bytes(), 'new': new.read_bytes()}
    print('Fixed perl.exe', digest(target / 'usr/bin/perl.exe'), flush=True)
    print('Fixed bash.exe', digest(target / 'usr/bin/bash.exe'), flush=True)

    @contextmanager
    def select(label):
        if digest(path) != HASH['old']:
            raise RuntimeError('Base runtime has changed')
        try:
            if label != 'old':
                path.write_bytes(blobs[label])
            if digest(path) != HASH[label]:
                raise RuntimeError('Runtime verification failed')
            print('Runtime', label, HASH[label], flush=True)
            sp.run([target / 'usr/bin/uname.exe', '-srv'], check=True)
            sp.run([target / 'usr/bin/perl.exe', '-V:version', '-V:osname'], check=True)
            yield target
        finally:
            if label != 'old':
                path.write_bytes(blobs['old'])
            if digest(path) != HASH['old']:
                raise RuntimeError('Runtime restore failed')
    return select
