#!/usr/bin/env python3
"""Restricted Docker action broker. Only list, inspect and label-gated restart are exposed."""
import argparse
import http.client
import json
import os
import re
import socket
import stat
import struct
import sys
import urllib.parse

MAX_REQUEST = 4096
MAX_RESPONSE = 65536
CONTAINER_ID = re.compile(r"^[0-9a-f]{12,64}$")
LABEL_ENABLE = "watchdog.enable"
LABEL_RESTART = "watchdog.restart"


class BrokerError(Exception):
    pass


class UnixHTTPConnection(http.client.HTTPConnection):
    def __init__(self, path, timeout=5):
        super().__init__("localhost", timeout=timeout)
        self.socket_path = path

    def connect(self):
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(self.timeout)
        sock.connect(self.socket_path)
        self.sock = sock


class DockerAPI:
    def __init__(self, socket_path):
        self.socket_path = socket_path
        self.api_version = None

    def request(self, method, path):
        conn = UnixHTTPConnection(self.socket_path)
        try:
            conn.request(method, path, headers={"Host": "docker", "Connection": "close"})
            response = conn.getresponse()
            body = response.read(MAX_RESPONSE + 1)
            if len(body) > MAX_RESPONSE:
                raise BrokerError("Docker response exceeded the size limit")
            if response.status < 200 or response.status >= 300:
                raise BrokerError("Docker API request failed")
            return body
        finally:
            conn.close()

    def versioned(self, method, path):
        if self.api_version is None:
            data = json.loads(self.request("GET", "/version"))
            version = data.get("ApiVersion", "")
            if not isinstance(version, str) or not re.fullmatch(r"[0-9]+\.[0-9]+", version):
                raise BrokerError("Docker daemon returned an invalid API version")
            self.api_version = version
        return self.request(method, "/v" + self.api_version + path)

    def list_monitored(self):
        filters = urllib.parse.quote(json.dumps({"label": [LABEL_ENABLE + "=true"]}, separators=(",", ":")))
        raw = self.versioned("GET", "/containers/json?all=1&filters=" + filters)
        rows = json.loads(raw)
        if not isinstance(rows, list):
            raise BrokerError("Invalid container list from Docker")
        ids = []
        for row in rows:
            cid = row.get("Id") if isinstance(row, dict) else None
            if isinstance(cid, str) and CONTAINER_ID.fullmatch(cid):
                ids.append(cid)
        return ids

    def inspect(self, container_id):
        if not CONTAINER_ID.fullmatch(container_id):
            raise BrokerError("Invalid container ID")
        raw = self.versioned("GET", "/containers/" + container_id + "/json")
        data = json.loads(raw)
        config = data.get("Config") or {}
        labels = config.get("Labels") or {}
        if labels.get(LABEL_ENABLE) != "true":
            raise BrokerError("Container is not enabled for monitoring")
        state = data.get("State") or {}
        health = (state.get("Health") or {}).get("Status", "none")
        name = data.get("Name", "")
        if not isinstance(name, str) or not name.startswith("/"):
            raise BrokerError("Invalid container name from Docker")
        return {
            "id": container_id,
            "name": name[1:],
            "status": state.get("Status", "unknown"),
            "health": health,
            "restart_allowed": labels.get(LABEL_RESTART) == "true",
        }

    def restart(self, container_id):
        # Re-read live labels immediately before the restart; never trust client state.
        details = self.inspect(container_id)
        if not details["restart_allowed"]:
            raise BrokerError("Automatic restart is not enabled for this container")
        self.versioned("POST", "/containers/" + container_id + "/restart?t=10")
        return {"restarted": True}


class ActionBroker:
    def __init__(self, docker_socket, client_uid):
        self.docker = DockerAPI(docker_socket)
        self.client_uid = client_uid

    def dispatch(self, request):
        if not isinstance(request, dict) or set(request) - {"action", "id"}:
            raise BrokerError("Invalid request fields")
        action = request.get("action")
        if action == "list_monitored" and set(request) == {"action"}:
            return {"containers": self.docker.list_monitored()}
        if action == "inspect" and set(request) == {"action", "id"}:
            return self.docker.inspect(self._id(request))
        if action == "restart" and set(request) == {"action", "id"}:
            return self.docker.restart(self._id(request))
        raise BrokerError("Unsupported broker action")

    @staticmethod
    def _id(request):
        value = request.get("id")
        if not isinstance(value, str) or not CONTAINER_ID.fullmatch(value):
            raise BrokerError("Invalid container ID")
        return value

    def serve(self, socket_path, group_id):
        parent = os.path.dirname(socket_path)
        os.makedirs(parent, mode=0o755, exist_ok=True)
        parent_stat = os.lstat(parent)
        if not stat.S_ISDIR(parent_stat.st_mode) or parent_stat.st_uid != 0 or parent_stat.st_mode & 0o022:
            raise BrokerError("Broker socket directory must be root-owned and not group/world writable")
        if os.path.lexists(socket_path):
            existing = os.lstat(socket_path)
            if not stat.S_ISSOCK(existing.st_mode) or existing.st_uid != 0:
                raise BrokerError("Refusing to replace an unsafe broker socket path")
            os.unlink(socket_path)
        server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        old_umask = os.umask(0o117)
        try:
            server.bind(socket_path)
        finally:
            os.umask(old_umask)
        os.chown(socket_path, 0, group_id)
        os.chmod(socket_path, 0o660)
        server.listen(16)
        try:
            while True:
                conn, _ = server.accept()
                with conn:
                    conn.settimeout(3)
                    try:
                        peer_pid, peer_uid, _peer_gid = struct.unpack("3i", conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
                        if peer_uid != self.client_uid:
                            raise BrokerError("Unauthorized broker client")
                        chunks = []
                        total = 0
                        while True:
                            chunk = conn.recv(min(1024, MAX_REQUEST + 1 - total))
                            if not chunk:
                                break
                            chunks.append(chunk)
                            total += len(chunk)
                            if total > MAX_REQUEST:
                                raise BrokerError("Invalid request size")
                            if b"\\n" in chunk:
                                joined = b"".join(chunks)
                                if joined.count(b"\\n") != 1 or not joined.endswith(b"\\n"):
                                    raise BrokerError("Invalid request framing")
                                break
                        raw = b"".join(chunks)
                        if not raw.endswith(b"\\n"):
                            raise BrokerError("Incomplete request")
                        request = json.loads(raw[:-1].decode("utf-8"))
                        result = self.dispatch(request)
                        payload = {"ok": True, "result": result}
                    except Exception as exc:
                        payload = {"ok": False, "error": str(exc) if isinstance(exc, BrokerError) else "Broker request failed"}
                    encoded = json.dumps(payload, separators=(",", ":")).encode("utf-8")
                    if len(encoded) > MAX_RESPONSE:
                        encoded = b'{"ok":false,"error":"Response too large"}'
                    conn.sendall(encoded + b"\\n")
        finally:
            server.close()
            try:
                os.unlink(socket_path)
            except FileNotFoundError:
                pass


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--docker-socket", default="/var/run/docker.sock")
    parser.add_argument("--broker-socket", default="/run/docker-watchdog/broker.sock")
    parser.add_argument("--client-uid", type=int, required=True)
    parser.add_argument("--socket-group", type=int, required=True)
    args = parser.parse_args()
    if os.geteuid() != 0:
        print("Broker must run as root", file=sys.stderr)
        return 1
    try:
        ActionBroker(args.docker_socket, args.client_uid).serve(args.broker_socket, args.socket_group)
    except (OSError, BrokerError) as exc:
        print("docker-watchdog broker: " + str(exc), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
