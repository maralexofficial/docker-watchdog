#!/usr/bin/env python3
"""One-request Unix-socket broker fixture for the container smoke test."""
import json
import os
import socket
import struct
import sys

path = sys.argv[1]
expected_uid = int(sys.argv[2])
server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
try:
    server.bind(path)
    os.chmod(path, 0o660)
    server.listen(1)
    connection, _ = server.accept()
    with connection:
        credentials = connection.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i"))
        _pid, uid, _gid = struct.unpack("3i", credentials)
        if uid != expected_uid:
            raise SystemExit(f"unexpected peer UID: {uid}, expected {expected_uid}")
        request = b""
        while b"\n" not in request:
            chunk = connection.recv(4096)
            if not chunk:
                raise SystemExit("client disconnected before request")
            request += chunk
            if len(request) > 4096:
                raise SystemExit("request too large")
        message = json.loads(request.split(b"\n", 1)[0].decode("utf-8"))
        if message != {"action": "list_monitored"}:
            raise SystemExit(f"unexpected request: {message!r}")
        connection.sendall(b'{"ok":true,"result":{"containers":[]}}\n')
finally:
    server.close()
