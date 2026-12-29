#!/usr/bin/env python3
"""http-test-server.py -- the PC side of test/HTTP-FILE.f.

    python util/http-test-server.py          for CSpect, on this PC only
    python util/http-test-server.py --lan    for the real Next, on the LAN

    GET  /<bits>/<count>   count bytes; byte i is (7*i + i/256) cut to 7
                           or 8 bits, so that a lost, doubled or changed
                           byte shows. 7 bits are for the ESP of CSpect
    GET  /screen/<bits>    a SCREEN$ of 6912 bytes
    POST /screen/<bits>    200 if the body is that same picture, else 409
    GET  /short            a body shorter than its Content-Length
    POST /echo             the same body back, with the same Content-Type
Anything else is a 404. Stop it with Ctrl-C.

With --lan headers and body leave in two writes, as from many servers.
Without, in one: on 2026-12-29 CSpect never passed on the second write
when the connection was closed right after it (nothing in its
ESPLogFile.txt), so there the test could not say anything of vForth.
"""
import socket
import sys
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = 8766


def pattern(bits, count):
    mask = (1 << bits) - 1
    return bytes((7 * i + (i >> 8)) & mask for i in range(count))


def screen(bits):
    """A ball over a floor in perspective, as the ULA wants it."""
    # ordered dithering: a dot is lit when the light there, 0-1, is over
    # its threshold, which changes from dot to dot in a square of 4x4
    grid = (0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5)
    out = bytearray(6912)
    for y in range(192):
        for x in range(256):
            u, v = (x - 128) / 68, (y - 88) / 68
            r = u * u + v * v
            if r < 1:           # the light comes from the upper left
                light = max(0.04, (-0.5 * u - 0.6 * v
                                   + 0.62 * (1 - r) ** 0.5))
            elif y >= 120:      # squares, wider as they come nearer
                z = 900 / (y - 112)
                light = 0.8 if (int((x - 128) * z / 60 + 100)
                                + int(z)) % 2 else 0.1
            else:
                light = 0.0
            if light > (grid[y % 4 * 4 + x % 4] + 0.5) / 16:
                # the odd order of the rows: y bits 7-6, 2-0, 5-3
                row = (y & 0xC0) | (y & 7) << 3 | (y >> 3) & 7
                out[row * 32 + x // 8] |= 0x80 >> x % 8
    for cy in range(24):
        for cx in range(32):
            ball = (cx - 15.5) ** 2 + (cy - 10.5) ** 2 < 74
            ink = 2 + cy // 4 % 6 if ball else 5
            out[6144 + cy * 32 + cx] = 0x40 | ink   # bright, on black
    mask = (1 << bits) - 1
    return bytes(b & mask for b in out)


def announced(path, out):
    """The Content-Length to declare: a false one for /short."""
    return len(out) + (40 if path == "/short" else 0)


def respond(method, path, ctype, body):
    """(status, type, body): also used by emu/test_http.py"""
    if method == "POST" and path == "/echo":
        return 200, ctype, body
    if path == "/short":
        return 200, "text/plain", b"x" * 60
    if path in ("/screen/7", "/screen/8"):
        picture = screen(int(path[-1]))
        if method == "GET":
            return 200, "application/octet-stream", picture
        good = body == picture
        return (200 if good else 409), "text/plain", b"same" * good
    try:
        _, bits, count = path.split("/")
        if method == "GET" and bits in "78" and 0 < int(count) <= 65535:
            return 200, "text/plain", pattern(int(bits), int(count))
    except ValueError:
        pass
    return 404, "text/plain", b"not here"


class Handler(BaseHTTPRequestHandler):
    timeout = 20            # a client that stops half way frees the server

    def answer(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        status, ctype, out = respond(self.command, self.path,
                                     self.headers.get("Content-Type", ""),
                                     body)
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(announced(self.path, out)))
        if "--lan" in sys.argv[1:]:
            self.end_headers()
            self.wfile.write(out)
        else:       # what end_headers() does, with the body added
            self._headers_buffer += [b"\r\n", out]
            self.flush_headers()
        if self.path.startswith("/screen") and self.command == "POST":
            print(f"    {len(body)} bytes of screen,", "as sent"
                  if status == 200 else "NOT as sent", flush=True)
        elif self.command == "POST":
            good = body == pattern(7, len(body)) or \
                body == pattern(8, len(body))
            print(f"    {len(body)} bytes received, {ctype},",
                  "as expected" if good else "NOT the pattern", flush=True)

    do_GET = do_POST = answer


class Server6(HTTPServer):
    address_family = socket.AF_INET6


def main():
    # Both the loopbacks: for localhost CSpect tries only ::1
    # (2026-12-26, see tcp-test-server.py)
    if "--lan" in sys.argv[1:]:
        servers = [HTTPServer(("0.0.0.0", PORT), Handler)]
    else:
        servers = [HTTPServer(("127.0.0.1", PORT), Handler),
                   Server6(("::1", PORT), Handler)]
    for s in servers:
        print("listening on", s.server_address[:2], flush=True)
        threading.Thread(target=s.serve_forever, daemon=True).start()
    while True:             # with a time-out, for Ctrl-C on Windows
        threading.Event().wait(1)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
