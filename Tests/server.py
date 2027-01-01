"""Local pages for the ad blocking tests. Prints its port, then serves until stopped."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
PAGE = b"""<!doctype html><script src="/88/tag.min.js"></script><script src="/normal.js"></script>
<div id=ad class="adsbox-square">Ad</div><div id=text>Article</div>"""
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        js = self.path.endswith('.js')
        body = (b'window.adRan=1' if 'tag' in self.path else b'window.normalRan=1') if js else PAGE
        self.send_response(200)
        self.send_header('Content-Type', 'text/javascript' if js else 'text/html')
        self.send_header('Cache-Control', 'no-store')
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a): pass
s = ThreadingHTTPServer(('127.0.0.1', 0), H)
print(s.server_port, flush=True)
s.serve_forever()
