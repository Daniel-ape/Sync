"""Serves the test clip with ranges, so that the player can jump in it."""
import http.server, os, re
data = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "clip.mkv"), "rb").read()
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def do_GET(self):
        m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        a = int(m[1]) if m else 0
        b = int(m[2]) + 1 if m and m[2] else len(data)
        part = data[a:b]
        self.send_response(206 if m else 200)
        self.send_header("Content-Type", "video/x-matroska"); self.send_header("Accept-Ranges", "bytes"); self.send_header("Content-Length", str(len(part)))
        if m: self.send_header("Content-Range", f"bytes {a}-{a+len(part)-1}/{len(data)}")
        self.end_headers()
        try: self.wfile.write(part)
        except OSError: pass
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", 8099), H).serve_forever()
