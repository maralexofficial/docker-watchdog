#!/usr/bin/env python3
"""Small client for the restricted Docker action broker."""
import argparse
import json
import socket
import sys

MAX_RESPONSE = 1048576


def call(path, request):
    payload = json.dumps(request, separators=(",", ":")).encode("utf-8")
    if len(payload) > 4096:
        raise RuntimeError("Request too large")
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.settimeout(5)
    try:
        sock.connect(path)
        sock.sendall(payload + b"\n")
        chunks = []
        total = 0
        while True:
            chunk = sock.recv(min(4096, MAX_RESPONSE + 1 - total))
            if not chunk:
                break
            chunks.append(chunk)
            total += len(chunk)
            if total > MAX_RESPONSE:
                raise RuntimeError("Broker response exceeded the size limit")
            if b"\n" in chunk:
                joined = b"".join(chunks)
                if joined.count(b"\n") != 1 or not joined.endswith(b"\n"):
                    raise RuntimeError("Invalid broker response framing")
                break
        raw = b"".join(chunks)[:-1]
    finally:
        sock.close()
    if not raw or len(raw) > MAX_RESPONSE:
        raise RuntimeError("Invalid broker response")
    response = json.loads(raw.decode("utf-8"))
    if not isinstance(response, dict) or response.get("ok") is not True:
        message = response.get("error", "Broker request failed") if isinstance(response, dict) else "Invalid broker response"
        raise RuntimeError(message)
    return response.get("result")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--socket", default="/run/docker-watchdog/broker.sock")
    sub = parser.add_subparsers(dest="action", required=True)
    list_parser = sub.add_parser("list")
    list_parser.add_argument("--ids-only", action="store_true")
    inspect = sub.add_parser("inspect")
    inspect.add_argument("container_id")
    inspect.add_argument("--field", choices=("name", "status", "health", "restart_allowed"), default="")
    restart = sub.add_parser("restart")
    restart.add_argument("container_id")
    args = parser.parse_args()
    request = {"action": {"list": "list_monitored", "inspect": "inspect", "restart": "restart"}[args.action]}
    if args.action != "list":
        request["id"] = args.container_id
    try:
        result = call(args.socket, request)
        if args.action == "list":
            if args.ids_only:
                print("\n".join(container["id"] for container in result["containers"]))
            else:
                for container in result["containers"]:
                    print(f'{container["name"]}\t{container["id"]}')
        elif args.action == "inspect" and args.field:
            value = result[args.field]
            print(str(value).lower() if isinstance(value, bool) else value)
        else:
            print(json.dumps(result, separators=(",", ":")))
    except (OSError, ValueError, RuntimeError) as exc:
        print("docker-watchdog broker client: " + str(exc), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
