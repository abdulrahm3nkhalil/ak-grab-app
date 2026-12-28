#!/usr/bin/env python3
"""Serve the emulator smoke fixtures, with a deliberately slow path.

The cases that need a download to still be running when a frame is taken cannot use a fast
fixture: a 1MB file over the emulator's host loopback is over in about a second. The same file is
served under /slow/ one chunk at a time at --rate bytes per second, so a case can photograph a
queue row and then let the download finish instead of leaving it to be resumed.

Every other path is served normally, from the same directory.
"""
import argparse
import functools
import os
import time
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

SLOW_PREFIX = "/slow/"


class Handler(SimpleHTTPRequestHandler):
    rate = 0

    def do_GET(self):
        if not self.rate or not self.path.startswith(SLOW_PREFIX):
            return super().do_GET()
        name = os.path.basename(self.path[len(SLOW_PREFIX):].split("?")[0])
        path = os.path.join(self.directory, name)
        if not os.path.isfile(path):
            self.send_error(404, "no such fixture")
            return
        size = os.path.getsize(path)
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(size))
        self.end_headers()
        chunk = max(1024, self.rate // 10)
        with open(path, "rb") as handle:
            while True:
                data = handle.read(chunk)
                if not data:
                    return
                try:
                    self.wfile.write(data)
                except (BrokenPipeError, ConnectionResetError):
                    return
                time.sleep(chunk / float(self.rate))

    def log_message(self, fmt, *args):
        print("%s - %s" % (self.address_string(), fmt % args), flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8768)
    parser.add_argument("--dir", required=True)
    parser.add_argument("--rate", type=int, default=0, help="bytes per second under /slow/")
    args = parser.parse_args()
    Handler.rate = args.rate
    server = ThreadingHTTPServer(
        ("0.0.0.0", args.port), functools.partial(Handler, directory=args.dir)
    )
    print("serving %s on %d, /slow/ at %d bytes/s" % (args.dir, args.port, args.rate), flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
