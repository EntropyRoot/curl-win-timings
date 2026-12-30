"""Record native exit status for a test process tree via its own Windows Job.

No job limits, termination policy, system-wide tracing or changes to the
programs being tested. Completion notifications are best effort.
"""
import collections
import ctypes as C
from ctypes import wintypes as W
from pathlib import Path
import threading
import time

k = C.WinDLL("kernel32", use_last_error=True)
for f in (k.CreateJobObjectW, k.CreateIoCompletionPort, k.OpenProcess, k.GetCurrentProcess):
    f.restype = W.HANDLE


class Link(C.Structure):
    _fields_ = [('key', W.HANDLE), ('port', W.HANDLE)]


def check(ok):
    if not ok:
        raise C.WinError(C.get_last_error())
    return ok


class Exits:
    """Only call inside the disposable Python observer process."""
    def __init__(self, q):
        self.q = q
        self.job = W.HANDLE(check(k.CreateJobObjectW(None, None)))
        self.port = W.HANDLE(check(k.CreateIoCompletionPort(W.HANDLE(-1), None, 0, 1)))
        params = Link(1, self.port)
        check(k.SetInformationJobObject(self.job, 7, C.byref(params), C.sizeof(params)))
        check(k.AssignProcessToJobObject(self.job, W.HANDLE(k.GetCurrentProcess())))
        self.names = {}
        self.counts = collections.Counter()
        self.thread = threading.Thread(target=self.process, daemon=True)
        self.thread.start()

    def process(self):
        message, key, value = W.DWORD(), C.c_size_t(), C.c_size_t()
        while True:
            if not k.GetQueuedCompletionStatus(self.port, C.byref(message), C.byref(key),
                                               C.byref(value), -1):
                self.q.put(('diagnostic', f'port-error {C.get_last_error()}'))
                return
            pid = value.value
            if message.value == 6:  # JOB_OBJECT_MSG_NEW_PROCESS
                self.counts['new'] += 1
                h = W.HANDLE(k.OpenProcess(0x00101000, False, pid))  # synchronize + limited query
                if not h:
                    self.counts['missed'] += 1
                    continue
                length = W.DWORD(1024)
                path = C.create_unicode_buffer(length.value)
                name = 'unknown'
                if k.QueryFullProcessImageNameW(h, 0, path, C.byref(length)):
                    filename = Path(path.value).name.lower()
                    if filename in ('perl.exe', 'curl.exe', 'servers.exe', 'units.exe',
                                    'tunits.exe', 'libtests.exe', 'tstunnel.exe', 'ssh.exe',
                                    'sh.exe', 'bash.exe', 'cmake.exe', 'ninja.exe', 'cmd.exe',
                                    'taskkill.exe', 'tasklist.exe', 'powershell.exe', 'sshd.exe'):
                        name = filename
                self.names[pid] = h, name
                if name == 'taskkill.exe':
                    self.q.put(('diagnostic', f'taskkill-created {pid}'))
            elif message.value in (7, 8):
                item = self.names.pop(pid, None)
                if item is None:
                    continue
                h, name = item
                code = W.DWORD()
                try:
                    if k.WaitForSingleObject(h, 50) != 0 or not k.GetExitCodeProcess(h, C.byref(code)):
                        self.counts['unavailable'] += 1
                        continue
                    self.counts['exits'] += 1
                    if code.value >= 0x80000000:
                        self.counts['ntstatus'] += 1
                    if (code.value and name not in ('sh.exe', 'cmd.exe')) or name in ('units.exe', 'libtests.exe', 'curl.exe'):
                        self.q.put(('native', f'{time.time():.6f} {pid} {name} 0x{code.value:08x}'))
                finally:
                    k.CloseHandle(h)

    def state(self):
        active = collections.Counter(n for _, n in self.names.copy().values())
        return f'notify={dict(self.counts)} live={dict(active)}'
