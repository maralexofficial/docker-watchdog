#!/usr/bin/env python3
"""Fail-closed validation and initialization for container persistent mounts."""

from __future__ import annotations

import argparse
import os
import stat
import sys
from pathlib import Path


def fail(message: str) -> int:
    print(f"[docker-watchdog-persistence] [ERROR] {message}", file=sys.stderr)
    return 1


def mount_targets(mountinfo: Path) -> set[str]:
    targets: set[str] = set()
    try:
        lines = mountinfo.read_text(encoding="utf-8").splitlines()
    except OSError as exc:
        raise RuntimeError(f"cannot read mount table: {exc}") from exc
    for line in lines:
        fields = line.split()
        if len(fields) < 6:
            continue
        # mountinfo encodes spaces and backslashes as octal escapes.
        target = fields[4].replace("\\040", " ").replace("\\011", "\t").replace("\\134", "\\")
        targets.add(target.rstrip("/") or "/")
    return targets


def real_directory(path: Path) -> None:
    if path.is_symlink() or not path.is_dir():
        raise RuntimeError(f"required path is not a real directory: {path}")


def real_regular_file(path: Path) -> None:
    if path.is_symlink() or not path.is_file():
        raise RuntimeError(f"required path is not a regular file: {path}")


def ensure_private_directory(path: Path) -> None:
    if path.exists() or path.is_symlink():
        real_directory(path)
    else:
        path.mkdir(mode=0o700)
    os.chmod(path, 0o700)
    if not os.access(path, os.W_OK | os.X_OK):
        raise RuntimeError(f"directory is not writable by the runtime user: {path}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default="/opt/docker-watchdog")
    parser.add_argument("--mountinfo", default="/proc/self/mountinfo")
    args = parser.parse_args()

    root = Path(args.root)
    config = root / ".env"
    data = root / "var"
    logs = root / "log"
    try:
        targets = mount_targets(Path(args.mountinfo))
        for path in (config, data, logs):
            if str(path) not in targets:
                raise RuntimeError(f"required persistent mount is missing: {path}")
        real_regular_file(config)
        if not os.access(config, os.R_OK):
            raise RuntimeError(f"configuration is not readable: {config}")
        real_directory(data)
        real_directory(logs)
        if not os.access(logs, os.W_OK | os.X_OK):
            raise RuntimeError(f"log mount is not writable by the runtime user: {logs}")
        ensure_private_directory(data / "states")
        ensure_private_directory(data / "maintenance")
    except (OSError, RuntimeError) as exc:
        return fail(str(exc))

    print("[docker-watchdog-persistence] [INFO] Persistent mounts validated.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
