"""Measure PING/PONG on the same server binary after the suite."""
import csv
import ctypes as ct
from ctypes import wintypes as wt
import os
from pathlib import Path
import random
import statistics
import subprocess
import sys
import tempfile
import threading
import time


# Randomize arrival relative to the scheduler tick. A low-resolution sleep
# in this driver can land on the same tick as the waiter in sockfilt.
kernel = ct.WinDLL('kernel32', use_last_error=True)
create = kernel.CreateWaitableTimerExW
create.argtypes = (ct.c_void_p, wt.LPCWSTR, wt.DWORD, wt.DWORD)
create.restype = wt.HANDLE
arm = kernel.SetWaitableTimer
arm.argtypes = (wt.HANDLE, ct.POINTER(ct.c_longlong), wt.LONG,
                ct.c_void_p, ct.c_void_p, wt.BOOL)
wait = kernel.WaitForSingleObject
wait.argtypes = (wt.HANDLE, wt.DWORD)
kernel.CloseHandle.argtypes = (wt.HANDLE,)


def pause(us):
    due = ct.c_longlong(-10 * us)
    if not arm(clock, ct.byref(due), 0, None, None, False) or wait(clock, 2000):
        raise RuntimeError('timer failed')


def sample(server, mode, gaps, block, output):
    env = dict(os.environ, SF_WAIT=mode)
    cmd = [str(server), 'sockfilt', '--bindonly', '--port', '0',
           '--pidfile', 'sf.pid', '--logfile', 'NUL']
    with tempfile.TemporaryDirectory() as tmp, subprocess.Popen(
            cmd, cwd=tmp, env=env, stdin=subprocess.PIPE,
            stdout=subprocess.PIPE) as p:
        timer = threading.Timer(30, p.kill)
        timer.start()
        try:
            def ping():
                p.stdin.write(b'PING\n')
                p.stdin.flush()
                if p.stdout.read(5) != b'PONG\n':
                    raise RuntimeError('missing PONG')

            for _ in range(4):
                ping()
            times = []
            for i, delay in enumerate(gaps):
                start = time.perf_counter_ns()
                pause(delay)
                before = time.perf_counter_ns()
                ping()
                after = time.perf_counter_ns()
                times.append((after - before) / 1e6)
                output.writerow([mode, block, i, delay,
                                 (before - start) / 1e6, times[-1]])
            print(mode, block, 'median ms', statistics.median(times))
            p.stdin.write(b'QUIT\n')
            p.stdin.flush()
            if p.wait(3):
                raise RuntimeError('sockfilt failed')
        finally:
            timer.cancel()
            if p.poll() is None:
                p.kill()


if __name__ == '__main__':
    rng = random.Random(24531)
    clock = create(None, None, 2, 0x100002)
    if not clock:
        raise ct.WinError(ct.get_last_error())
    first = sys.argv[3]
    with open(sys.argv[2], 'w', newline='') as f:
        writer = csv.writer(f)
        writer.writerow(['variant', 'block', 'i', 'target_us', 'gap_ms', 'rtt_ms'])
        for block, order in enumerate((first, first[::-1])):
            delays = [rng.randrange(1500, 31750) for _ in range(100)]
            for kind in order:
                sample(Path(sys.argv[1]).resolve(), kind, delays, block, writer)
    kernel.CloseHandle(clock)
