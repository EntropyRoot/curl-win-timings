"""Read aggregate performance and desktop data. Do not change any limits."""
import ctypes as C
from ctypes import wintypes as W
from pathlib import Path
import os
import subprocess

k = C.WinDLL("kernel32", use_last_error=True)
u = C.WinDLL("user32", use_last_error=True)
ps = C.WinDLL("psapi", use_last_error=True)
evt = C.WinDLL("wevtapi", use_last_error=True)


class Info(C.Structure):
    _fields_ = [('size', W.DWORD)] + [(n, C.c_size_t) for n in
        ('commit', 'limit', 'peak', 'ram', 'free', 'cache', 'kernel',
         'paged', 'nonpaged', 'pagesize')] + [(n, W.DWORD) for n in
        ('handles', 'processes', 'threads')]


def session():
    sid = W.DWORD()
    k.ProcessIdToSessionId(os.getpid(), C.byref(sid))
    u.GetThreadDesktop.restype = W.HANDLE
    desk = W.HANDLE(u.GetThreadDesktop(k.GetCurrentThreadId()))
    heap = W.DWORD()
    size = W.DWORD()
    u.GetUserObjectInformationW(desk, 5, C.byref(heap), C.sizeof(heap), C.byref(size))
    return f'session={sid.value} desktop-kib={heap.value}'


def counters():
    i = Info()
    if not ps.GetPerformanceInfo(C.byref(i), C.sizeof(i)):
        return 'counter-error=' + str(C.get_last_error())
    used = i.commit * i.pagesize // 1048576
    avail = i.free * i.pagesize // 1048576
    limit = i.limit * i.pagesize // 1048576
    gui = u.GetGuiResources(W.HANDLE(-2), 1)
    gdi = u.GetGuiResources(W.HANDLE(-2), 0)
    return (f'procs={i.processes} threads={i.threads} handles={i.handles} '
            f'commit-mib={used}/{limit} available-mib={avail} user={gui} gdi={gdi}')


def heap_warning():
    # Win32k event 243 indicates a desktop heap allocation failure.
    evt.EvtQuery.restype = W.HANDLE
    query = ("*[System[(EventID=243) and (Provider[@Name='Microsoft-Windows-Win32k'] "
             "or Provider[@Name='Win32k']) and TimeCreated[timediff(@SystemTime) <= 600000]]]")
    handle = W.HANDLE(evt.EvtQuery(None, 'System', query, 0x201))
    if not handle:
        return 'query-error-' + str(C.get_last_error())
    record, num = W.HANDLE(), W.DWORD()
    try:
        if evt.EvtNext(handle, 1, C.byref(record), 200, 0, C.byref(num)):
            evt.EvtClose(record)
            return 'yes'
        err = C.get_last_error()
        return 'no' if err == 259 else 'read-error-' + str(err)
    finally:
        evt.EvtClose(handle)


def probes(q):
    # Independent requests with no networking or output capture. Run at most once.
    suffix = 'Debug/' if os.environ.get('TOOLCHAIN') == 'msvc' else ''
    exe = Path(os.environ['SystemRoot']) / 'System32'
    for label, args in [('unit', [Path.cwd()/f'bld/tests/unit/{suffix}units.exe','unit4999','-']),
                        ('tool', [Path.cwd()/f'bld/src/{suffix}curl.exe','-q','--version']),
                        ('system-tool', [exe/'curl.exe','-q','--version']),
                        ('shell', [exe/'cmd.exe','/d','/c','exit','0'])]:
        try:
            rc = subprocess.run(args, stdin=subprocess.DEVNULL,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                timeout=3).returncode
            info = f'0x{rc & 0xffffffff:08x}'
        except OSError as e:
            info = 'start-error-' + str(e.winerror)
        except subprocess.TimeoutExpired:
            info = 'timeout'
        q.put(('diagnostic', f'probe {label} {info}'))
