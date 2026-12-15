"""Compare two complete toolchains. Keep Perl consistent from CMake to test."""
from pathlib import Path
import os
import shutil
import subprocess as sp
import urllib.request
import zipfile

import legacy
import runtimes

GIT = ('v2.55.0.windows.5/PortableGit-2.55.0.5-64-bit.7z.exe',
       '5aa8a20f6e9abb2c755f0e73c91c687701a46b309ad84a0ca6509380fa4ae290')
CMAKE = 'cmake-3.21.7-windows-x86_64'
CMAKE_HASH = '4c4840e2dc2bf82e8a16081ff506bba54f3a228b91ce36317129fed4035ef2e3'
CMAKE_BASE = 'https://github.com/Kitware/CMake/releases/download/v3.21.7/'
NATIVE = 'e55be2d89f2756f540a8f2acf18cd14bf275d1187a32d5189946ee5c896bcf03'
ROOT = Path(__file__).resolve().parent


def cmake(cache, base):
    archive = cache / (CMAKE + '.zip')
    if not archive.is_file():
        with urllib.request.urlopen(CMAKE_BASE + archive.name, timeout=120) as src:
            with archive.open('xb') as f:
                shutil.copyfileobj(src, f)
    if runtimes.digest(archive) != CMAKE_HASH:
        raise ValueError('Wrong CMake archive')
    with zipfile.ZipFile(archive) as files:
        files.extractall(base)
    exe = base / CMAKE / 'bin/cmake.exe'
    sp.run([exe, '--version'], check=True)
    return exe


def stage(cache, base):
    cache.mkdir(exist_ok=True)
    base.mkdir()
    old, new = base / 'msys', base / 'pgit'
    legacy.stage(cache, old)
    runtimes.extract(runtimes.package(GIT, cache), new, r'usr\*', r'etc\*',
                     r'bin\*', r'mingw64\bin\*')
    if runtimes.digest(new / runtimes.RUNTIME) != NATIVE:
        raise ValueError('Unexpected runtime')
    (new / 'tmp').mkdir(exist_ok=True)
    shutil.copytree(new / 'mingw64/bin', old / 'mingw64/bin')
    cmake(cache, base)
    for name in (old, new):
        dist = name / 'usr/bin'
        print('Toolchain', name.name, flush=True)
        sp.run([dist / 'perl.exe', '-V:version', '-V:osname'], check=True)
        sp.run([dist / 'uname.exe', '-srv'], check=True)
        for exe in [dist / 'perl.exe', dist / 'msys-2.0.dll',
                    name / 'mingw64/bin/curl.exe']:
            print(exe.name, runtimes.digest(exe), flush=True)
        sp.run([name / 'mingw64/bin/curl.exe', '-V'], check=True)


def build(base, dist, generator, variant=''):
    env = os.environ.copy()
    if generator not in ('vs', 'ninja'):
        raise ValueError(generator)
    sp.run([ROOT / 'compatible.cmd', base / CMAKE / 'bin/cmake.exe',
            base / dist / 'usr/bin', generator, variant], env=env, check=True)
    perl = (base / dist / 'usr/bin/perl.exe').as_posix()
    cache = Path('src/b/CMakeCache.txt').read_text(encoding='utf8')
    entry = 'PERL_EXECUTABLE:FILEPATH=' + perl
    if entry.lower() not in cache.lower():
        raise ValueError('Check the interpreter in CMakeCache.txt')
    print(entry, flush=True)


def compare(bench, ref, order, mask):
    base = Path.cwd()
    stage(base / 'packages', base / 'tools')
    for name in ['msys', 'pgit']:
        directory = base / name
        directory.mkdir()
        os.chdir(directory)
        bench.prepare(bench.REVS[ref], 'compatible',
                      toolchain=(base / 'tools', name, 'vs'))
    a, b = ('msys', 'pgit') if order == 'ab' else ('pgit', 'msys')
    block = [(a, 'base'), (b, 'base'), (b, 'wait'), (a, 'wait')]
    success = True
    for i, (name, op) in enumerate(block + block[::-1]):
        os.chdir(base / name)
        label = f'{i:02d}-j10-{op}-{name}'
        if not bench.run(label, 'compatible', 10, mask, op, '/mingw64/bin/curl.exe',
                         base / 'tools' / name / 'usr/bin/bash.exe'):
            success = False
    return int(not success)
