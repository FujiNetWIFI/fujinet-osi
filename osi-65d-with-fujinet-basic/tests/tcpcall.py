#!/usr/bin/env python3
"""tcpcall.py PORT TEXT OUT -- calls 127.0.0.1:PORT until it answers, sends TEXT and
CR, and writes what comes back in the next few seconds to OUT (NACCEPT's caller)."""
import socket
import sys
import time

port, text, out = int(sys.argv[1]), sys.argv[2], sys.argv[3]
deadline = time.time() + 600
while time.time() < deadline:
    try:
        sock = socket.create_connection(("127.0.0.1", port), timeout=2)
        break
    except OSError:
        time.sleep(1)
else:
    sys.exit("tcpcall: nobody listened")
time.sleep(1)
sock.sendall(text.encode() + b"\r")
sock.settimeout(1)
got = b""
end = time.time() + 20
while time.time() < end:
    try:
        part = sock.recv(256)
        if not part:
            break
        got += part
    except socket.timeout:
        if got:
            break
with open(out, "wb") as dst:
    dst.write(got)
sock.close()
