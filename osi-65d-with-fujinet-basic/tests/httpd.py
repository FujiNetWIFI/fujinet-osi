#!/usr/bin/env python3
"""httpd.py PORT DIR -- the rig's web server, on 127.0.0.1 in the rig's namespace.

Files from DIR, plus:
  /PRIVATE/...  HTTP Basic: OPERATOR / SECRET, else 401; answers WELCOME OPERATOR
  /ECHOHDR      answers the request's X-FUJINET header
  /ECHOPOST     answers what was POSTed
"""
import base64
import http.server
import sys


class Handler(http.server.SimpleHTTPRequestHandler):
    def reply(self, code, body, ctype="text/plain"):
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("X-Rig", "OSI")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.upper()
        if path.startswith("/PRIVATE"):
            want = "Basic " + base64.b64encode(b"OPERATOR:SECRET").decode()
            if self.headers.get("Authorization") != want:
                self.send_response(401)
                self.send_header("WWW-Authenticate", 'Basic realm="rig"')
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            return self.reply(200, "WELCOME OPERATOR\r\n")
        if path.startswith("/ECHOHDR"):
            return self.reply(200, "X=" + self.headers.get("X-FUJINET", "NONE") + "\r\n")
        return super().do_GET()

    def do_POST(self):
        size = int(self.headers.get("Content-Length", "0") or 0)
        body = self.rfile.read(size).decode("latin-1")
        print("POST %d bytes" % len(body), flush=True)
        return self.reply(200, "GOT " + body[:60] + "\r\n")


if __name__ == "__main__":
    port, root = int(sys.argv[1]), sys.argv[2]

    def handler(*args, **kwargs):
        return Handler(*args, directory=root, **kwargs)

    http.server.ThreadingHTTPServer(("127.0.0.1", port), handler).serve_forever()
