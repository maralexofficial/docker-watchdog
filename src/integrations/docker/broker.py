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
MAX_RESPONSE = 1048576
CONTAINER_ID = re.compile(r"^[0-9a-f]{12,64}$")
LABEL_PATTERN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$")


class BrokerError(Exception):
    pass


def peer_credentials(conn):
    """Return kernel-authenticated Linux peer credentials for a Unix socket."""
    raw = conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i"))
    return struct.unpack("3i", raw)


def authorize_uid(uid, expected_uid):
    """Return whether a peer UID may use the broker.

    The configured watchdog client UID is authorized, and so is root
    (UID 0) for administrative CLI use. Root already has direct access
    to the Docker Engine socket, so allowing it through the broker grants
    no new privilege; it only uses the same restricted protocol
    (list/inspect/label-gated restart) instead of the raw Docker API.
    Any other UID is rejected.
    """
    return uid == expected_uid or uid == 0


def authorize_peer(conn, expected_uid):
    """Authorize a Unix-socket client using kernel-provided peer credentials."""
    pid, uid, gid = peer_credentials(conn)
    if not authorize_uid(uid, expected_uid):
        raise BrokerError("Unauthorized broker client")
    return pid, uid, gid


def reject_duplicate_json_keys(pairs):
    """Reject ambiguous JSON objects instead of silently accepting the last key."""
    result = {}
    for key, value in pairs:
        if key in result:
            raise BrokerError("Duplicate JSON object key")
        result[key] = value
    return result


class UnixHTTPConnection(http.client.HTTPConnection):
    def __init__(self, path, timeout=5):
        super().__init__("localhost", timeout=timeout)
        self.socket_path = path

    def connect(self):
        try:
            socket_stat = os.stat(self.socket_path, follow_symlinks=False)
        except OSError as exc:
            raise BrokerError("Docker Engine socket is unavailable") from exc
        if not stat.S_ISSOCK(socket_stat.st_mode) or socket_stat.st_uid != 0:
            raise BrokerError("Docker Engine endpoint must be a root-owned Unix socket")
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(self.timeout)
        sock.connect(self.socket_path)
        self.sock = sock


class DockerAPI:
    def __init__(self, socket_path, enable_label, restart_label):
        self.socket_path = socket_path
        self.enable_label = enable_label
        self.restart_label = restart_label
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
        filters = urllib.parse.quote(json.dumps({"label": [self.enable_label + "=true"]}, separators=(",", ":")))
        raw = self.versioned("GET", "/containers/json?all=1&filters=" + filters)
        rows = json.loads(raw)
        if not isinstance(rows, list):
            raise BrokerError("Invalid container list from Docker")
        containers = []
        for row in rows:
            if not isinstance(row, dict):
                continue
            container_id = row.get("Id")
            if not isinstance(container_id, str) or not CONTAINER_ID.fullmatch(container_id):
                continue
            names = row.get("Names")
            if not isinstance(names, list) or not names or not isinstance(names[0], str):
                raise BrokerError("Docker returned a monitored container without a valid name")
            name = names[0]
            if not name.startswith("/") or len(name) < 2 or "/" in name[1:]:
                raise BrokerError("Docker returned an invalid monitored container name")
            containers.append({"id": container_id, "name": name[1:]})
        return containers

    def inspect(self, container_id):
        if not CONTAINER_ID.fullmatch(container_id):
            raise BrokerError("Invalid container ID")
        raw = self.versioned("GET", "/containers/" + container_id + "/json")
        data = json.loads(raw)
        config = data.get("Config") or {}
        labels = config.get("Labels") or {}
        if labels.get(self.enable_label) != "true":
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
            "restart_allowed": labels.get(self.restart_label) == "true",
        }

    def restart(self, container_id):
        # Re-read live labels immediately before the restart; never trust client state.
        details = self.inspect(container_id)
        if not details["restart_allowed"]:
            raise BrokerError("Automatic restart is not enabled for this container")
        self.versioned("POST", "/containers/" + container_id + "/restart?t=10")
        return {"restarted": True}


class ActionBroker:
    def __init__(self, docker_socket, client_uid, enable_label, restart_label):
        self.docker = DockerAPI(docker_socket, enable_label, restart_label)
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
                        authorize_peer(conn, self.client_uid)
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
                            if b"\n" in chunk:
                                joined = b"".join(chunks)
                                if joined.count(b"\n") != 1 or not joined.endswith(b"\n"):
                                    raise BrokerError("Invalid request framing")
                                break
                        raw = b"".join(chunks)
                        if not raw.endswith(b"\n"):
                            raise BrokerError("Incomplete request")
                        request = json.loads(raw[:-1].decode("utf-8"), object_pairs_hook=reject_duplicate_json_keys)
                        result = self.dispatch(request)
                        payload = {"ok": True, "result": result}
                    except Exception as exc:
                        payload = {"ok": False, "error": str(exc) if isinstance(exc, BrokerError) else "Broker request failed"}
                    encoded = json.dumps(payload, separators=(",", ":")).encode("utf-8")
                    if len(encoded) > MAX_RESPONSE:
                        encoded = b'{"ok":false,"error":"Response too large"}'
                    conn.sendall(encoded + b"\n")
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
    parser.add_argument("--enable-label", default="watchdog.enable")
    parser.add_argument("--restart-label", default="watchdog.restart")
    args = parser.parse_args()
    if not re.fullmatch(r"/run/docker-watchdog/[A-Za-z0-9_.-]+\.sock", args.broker_socket):
        parser.error("Broker socket must be directly inside /run/docker-watchdog")
    if not LABEL_PATTERN.fullmatch(args.enable_label) or not LABEL_PATTERN.fullmatch(args.restart_label) or args.enable_label == args.restart_label:
        parser.error("Docker label names must be distinct valid label keys")
    if not (0 <= args.client_uid <= 2147483647):
        parser.error("--client-uid must be a non-negative Linux UID")
    if not (0 <= args.socket_group <= 2147483647):
        parser.error("--socket-group must be a non-negative Linux GID")
    if os.geteuid() != 0:
        print("Broker must run as root", file=sys.stderr)
        return 1
    try:
        ActionBroker(args.docker_socket, args.client_uid, args.enable_label, args.restart_label).serve(args.broker_socket, args.socket_group)
    except (OSError, BrokerError) as exc:
        print("docker-watchdog broker: " + str(exc), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
