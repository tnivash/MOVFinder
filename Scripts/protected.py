#!/usr/bin/env python3
"""Serves a folder only to requests that name the sample site as their referer,
like a video host that blocks TVs. Supports byte ranges and sends no CORS headers."""
import pathlib, re, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT, ROOT = int(sys.argv[1]), pathlib.Path(sys.argv[2]).resolve()


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if not self.headers.get("Referer", "").startswith("http://127.0.0.1:8765/"):
            return self.send_error(403)
        file = (ROOT / self.path.split("?")[0].lstrip("/")).resolve()
        if ROOT not in file.parents or not file.is_file():
            return self.send_error(404)
        data, status = file.read_bytes(), 200
        wanted = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if wanted:
            first = int(wanted[1])
            last = min(int(wanted[2] or len(data) - 1), len(data) - 1)
            total, data, status = len(data), data[first:last + 1], 206
        self.send_response(status)
        self.send_header("Content-Type", "application/x-mpegURL" if file.suffix == ".m3u8" else "text/plain")
        self.send_header("Content-Length", str(len(data)))
        if status == 206:
            self.send_header("Content-Range", "bytes %d-%d/%d" % (first, last, total))
        self.end_headers()
        self.wfile.write(data)


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
