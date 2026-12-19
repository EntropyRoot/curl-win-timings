"""Check whether sockfilt notices a socket read after DATA with an empty payload.

    python frames.py path/to/servers.exe [other/servers.exe ...]

The TCP peer writes one byte and waits. Only write another command to stdin
after the reply or a 500 ms timeout. Repeat with a one-byte DATA as a control.
"""
import csv
import socket
import subprocess
import sys
import tempfile
import threading
import time
from concurrent.futures import ThreadPoolExecutor, TimeoutError
from pathlib import Path


def frame(pipe):
    tag = pipe.read(5)
    if tag == b'DATA\n':
        assert pipe.read(6) == b'0001\n!'
    else:
        assert tag == b'PONG\n', tag
    return tag


def test(server, size):
    with socket.socket() as listener, tempfile.TemporaryDirectory() as tmp:
        listener.bind(('127.0.0.1', 0))
        listener.listen(1)
        listener.settimeout(4)
        command = [str(server.resolve()), 'sockfilt', '--ipv4', '--connect',
                   str(listener.getsockname()[1]), '--addr', '127.0.0.1',
                   '--pidfile', 'sf.pid', '--logfile', 'sf.log']
        with subprocess.Popen(command, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, cwd=tmp) as p:
            timer = threading.Timer(8, p.kill)
            timer.start()
            try:
                peer, _ = listener.accept()
                with peer, ThreadPoolExecutor(1) as pool:
                    peer.settimeout(3)
                    p.stdin.write(b'PING\n')
                    p.stdin.flush()
                    assert frame(p.stdout) == b'PONG\n'
                    p.stdin.write(b'DATA\n0001\nx' if size else b'DATA\n0000\n')
                    p.stdin.flush()
                    if size:
                        assert peer.recv(1) == b'x'
                    # Make sure the header was read before we send anything.
                    marker = b'> %d bytes data, server => client' % size
                    deadline = time.perf_counter() + 2
                    while marker not in Path(tmp, 'sf.log').read_bytes():
                        if time.perf_counter() > deadline:
                            raise RuntimeError('DATA header not read')
                        time.sleep(.002)
                    time.sleep(.02)
                    reply = pool.submit(frame, p.stdout)
                    start = time.perf_counter()
                    peer.sendall(b'!')
                    try:
                        assert reply.result(timeout=.5) == b'DATA\n'
                        delayed = False
                    except TimeoutError:
                        delayed = True
                    ms = (time.perf_counter() - start) * 1000
                    p.stdin.write(b'PING\n')
                    p.stdin.flush()
                    # A late DATA and the new PONG can arrive in either order.
                    assert {reply.result(timeout=2), frame(p.stdout)} == {
                        b'PONG\n', b'DATA\n'}
                    p.stdin.write(b'QUIT\n')
                    p.stdin.flush()
                    assert p.wait(timeout=2) == 0
                    assert p.stdout.read() == b''
                    return int(delayed), round(ms, 3)
            finally:
                timer.cancel()
                if p.poll() is None:
                    p.kill()


if __name__ == '__main__':
    if not __debug__ or len(sys.argv) < 2:
        sys.exit('Run python frames.py servers.exe [other.exe ...] without -O')
    output = csv.writer(sys.stdout, lineterminator='\n')
    output.writerow(['binary', 'trial', 'size', 'timeout', 'wait_ms'])
    servers = list(map(Path, sys.argv[1:]))
    for trial in range(6):
        for exe in servers:
            for n in (trial % 2, 1 - trial % 2):
                output.writerow([exe.name, trial, n, *test(exe, n)])
        servers.reverse()
