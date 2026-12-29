#!/usr/bin/env python3
"""tcp-test-server.py -- the PC side of test/TCP-BIG.f.

    python util/tcp-test-server.py          for CSpect, on this PC only
    python util/tcp-test-server.py --lan    for the real Next, on the LAN

A client sends one line,  <bits> <count>  such as  8 8000 . The answer is
count bytes, then the connection is closed. Byte i is (7*i + i/256), cut
to 7 or 8 bits: a lost, doubled or changed byte shows, and so does a lost
block of 256. 7 bits are for the ESP of CSpect. Stop it with Ctrl-C.
"""
import select
import socket
import sys

PORT = 8765


def pattern(bits, count):
    mask = (1 << bits) - 1
    return bytes((7 * i + (i >> 8)) & mask for i in range(count))


def main():
    # On this PC both the loopbacks: CSpect seems to try only the first
    # address of a name, and for localhost that is ::1 (2026-12-26). For
    # the name 127.0.0.1 it is the fe80:: of the network card, where
    # nobody answers, and CSpect hangs.
    if "--lan" in sys.argv[1:]:
        srvs = [socket.create_server(("0.0.0.0", PORT))]
    else:
        srvs = [socket.create_server(("127.0.0.1", PORT)),
                socket.create_server(("::1", PORT), family=socket.AF_INET6)]
    for srv in srvs:
        print("listening on", srv.getsockname()[:2], flush=True)
    while True:
        # the time-out is there for Ctrl-C to work on Windows
        for srv in select.select(srvs, [], [], 1)[0]:
            conn, peer = srv.accept()
            with conn:
                conn.settimeout(20)
                try:
                    line = conn.makefile("rb").readline(32)
                    bits, count = (int(x) for x in line.split())
                    if bits not in (7, 8) or not 0 < count <= 65535:
                        raise ValueError("out of range")
                    conn.sendall(pattern(bits, count))
                    print(f"{peer[0]}: {count} bytes, {bits} bits",
                          flush=True)
                except (OSError, ValueError) as e:
                    print(f"{peer[0]}: {e}", flush=True)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
