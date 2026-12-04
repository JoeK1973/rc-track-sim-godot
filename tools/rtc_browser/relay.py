# Tiny SDP mailbox for the browser <-> Godot WebRTC test. GET/POST /box/<name>.
import http.server, sys
box = {}
class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=sys.argv[1], **k)
    def do_POST(self):
        n = self.path.split("/box/")[-1]
        box[n] = self.rfile.read(int(self.headers["Content-Length"]))
        self.send_response(200); self.send_header("Content-Length", "0"); self.end_headers()
    def do_GET(self):
        if self.path.startswith("/box/"):
            n = self.path.split("/box/")[-1]
            data = box.get(n, b"")
            self.send_response(200); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
            return
        super().do_GET()
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", 8770), H).serve_forever()
