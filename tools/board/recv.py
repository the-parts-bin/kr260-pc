#!/usr/bin/env python3
# recv.py DIR [HOST]: receives base64 POSTs from the board into DIR/NAME, on
# port 8766 (grab.sh, logic analyzer dumps)
import base64, http.server, os, sys
D = sys.argv[1]
os.makedirs(D, exist_ok=True)
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers['Content-Length'])
        data = base64.b64decode(self.rfile.read(n))
        with open(os.path.join(D, os.path.basename(self.path)), 'wb') as f:
            f.write(data)
        self.send_response(200); self.end_headers(); self.wfile.write(b'ok\n')
    def log_message(self, *a):
        pass
http.server.HTTPServer((sys.argv[2] if len(sys.argv) > 2 else '192.168.17.181', 8766), H).serve_forever()
