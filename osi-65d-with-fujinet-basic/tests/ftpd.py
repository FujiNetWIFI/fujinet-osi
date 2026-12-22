#!/usr/bin/env python3
"""ftpd.py PORT DIR -- just enough FTP for NLOGIN's test, on 127.0.0.1 in the rig's
namespace: USER OPERATOR / PASS SECRET or 530, then TYPE, SIZE, EPSV/PASV, RETR from
DIR. One file is all the FujiNet asks for."""
import os
import socket
import socketserver
import sys

ROOT = ""


class Session(socketserver.StreamRequestHandler):
    def say(self, text):
        self.wfile.write((text + "\r\n").encode())

    def handle(self):
        user = None
        authed = False
        listener = None
        self.say("220 rig ftp")
        for raw in self.rfile:
            line = raw.decode("latin-1").strip()
            verb, _sep, arg = line.partition(" ")
            verb = verb.upper()
            print("ftpd:", "PASS ****" if verb == "PASS" else line, flush=True)
            if verb == "USER":
                user = arg
                self.say("331 password")
            elif verb == "PASS":
                authed = user == "OPERATOR" and arg == "SECRET"
                self.say("230 in" if authed else "530 no")
            elif not authed and verb != "QUIT":
                self.say("530 log in first")
            elif verb in ("TYPE", "MODE", "STRU", "NOOP", "CWD", "OPTS"):
                self.say("200 ok")
            elif verb == "SYST":
                self.say("215 UNIX Type: L8")
            elif verb == "PWD":
                self.say('257 "/"')
            elif verb == "SIZE":
                path = os.path.join(ROOT, arg.lstrip("/"))
                if os.path.isfile(path):
                    self.say("213 %d" % os.path.getsize(path))
                else:
                    self.say("550 no such file")
            elif verb in ("EPSV", "PASV"):
                listener = socket.socket()
                listener.bind(("127.0.0.1", 0))
                listener.listen(1)
                port = listener.getsockname()[1]
                if verb == "EPSV":
                    self.say("229 Entering Extended Passive Mode (|||%d|)" % port)
                else:
                    self.say("227 Entering Passive Mode (127,0,0,1,%d,%d)" % (port >> 8, port & 255))
            elif verb == "RETR":
                path = os.path.join(ROOT, arg.lstrip("/"))
                if not os.path.isfile(path) or listener is None:
                    self.say("550 no such file")
                    continue
                self.say("150 here it comes")
                data, _peer = listener.accept()
                with open(path, "rb") as src:
                    data.sendall(src.read())
                data.close()
                listener.close()
                listener = None
                self.say("226 done")
            elif verb == "QUIT":
                self.say("221 bye")
                break
            else:
                self.say("502 not here")


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    ROOT = sys.argv[2]
    Server(("127.0.0.1", int(sys.argv[1])), Session).serve_forever()
