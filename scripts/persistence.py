#!/usr/bin/env python3
"""Create, verify and restore Docker Watchdog persistent-data archives.

Run on the host. Backups contain .env, var/ and log/; the live process lock
is deliberately excluded and is never restored.
"""

from __future__ import annotations

import argparse
import fcntl
import hashlib
import json
import os
import shutil
import stat
import sys
import tarfile
import tempfile
from datetime import datetime, timezone
from pathlib import Path, PurePosixPath

FORMAT_VERSION = 1
ALLOWED_ROOTS = {".env", "var", "log"}
MANIFEST = "docker-watchdog-backup.json"


def fail(message: str) -> int:
    print(f"[ERROR] {message}", file=sys.stderr)
    return 1


def safe_relative(name: str) -> str:
    path = PurePosixPath(name)
    if path.is_absolute() or not path.parts or any(part in ("", ".", "..") for part in path.parts):
        raise ValueError(f"unsafe archive path: {name}")
    if path.parts[0] not in ALLOWED_ROOTS:
        raise ValueError(f"archive contains an unexpected path: {name}")
    if name == "var/watchdog.lock":
        raise ValueError("archive must not contain the process lock")
    return path.as_posix()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def validate_source(root: Path) -> None:
    if root.is_symlink() or not root.is_dir():
        raise ValueError(f"data root must be a real directory: {root}")
    for name in (".env", "var", "log"):
        path = root / name
        if path.is_symlink() or (not path.is_file() if name == ".env" else not path.is_dir()):
            raise ValueError(f"required source path is missing or unsafe: {path}")


def collect(root: Path) -> tuple[list[Path], dict[str, str]]:
    files: list[Path] = []
    hashes: dict[str, str] = {}
    for top in (root / ".env", root / "var", root / "log"):
        candidates = [top] if top.is_file() else sorted(top.rglob("*"))
        if top.is_dir():
            files.append(top)
        for path in candidates:
            relative = path.relative_to(root).as_posix()
            if relative == "var/watchdog.lock":
                continue
            safe_relative(relative)
            if path.is_symlink():
                raise ValueError(f"refusing symlink in backup source: {relative}")
            info = path.lstat()
            if stat.S_ISDIR(info.st_mode):
                files.append(path)
            elif stat.S_ISREG(info.st_mode):
                files.append(path)
                if relative != "var/watchdog.lock":
                    hashes[relative] = sha256_file(path)
            else:
                raise ValueError(f"unsupported file type in backup source: {relative}")
    return files, hashes


def backup(root: Path, output: Path) -> None:
    validate_source(root)
    if output.exists() or output.is_symlink():
        raise ValueError(f"refusing to overwrite existing backup: {output}")
    lock = root / "var" / "watchdog.lock"
    if lock.is_symlink() or (lock.exists() and not lock.is_file()):
        raise ValueError("process lock path is unsafe")
    lock.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with lock.open("a+b") as lock_stream:
        try:
            fcntl.flock(lock_stream.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise ValueError("Watchdog is running; retry backup after it stops") from exc
        paths, hashes = collect(root)
        manifest = {
            "format_version": FORMAT_VERSION,
            "created_at": datetime.now(timezone.utc).isoformat(),
            "application_version": (root / "VERSION").read_text(encoding="utf-8").strip()
            if (root / "VERSION").is_file() else "unknown",
            "files": hashes,
            "excluded": ["var/watchdog.lock"],
        }
        output.parent.mkdir(parents=True, exist_ok=True)
        fd, temporary_name = tempfile.mkstemp(prefix=f".{output.name}.", dir=output.parent)
        os.close(fd)
        temporary = Path(temporary_name)
        try:
            with tarfile.open(temporary, "w:gz") as archive:
                for path in paths:
                    relative = path.relative_to(root).as_posix()
                    if relative == "var/watchdog.lock":
                        continue
                    archive.add(path, arcname=relative, recursive=False)
                payload = json.dumps(manifest, sort_keys=True, indent=2).encode("utf-8") + b"\n"
                import io
                info = tarfile.TarInfo(MANIFEST)
                info.size = len(payload)
                info.mode = 0o600
                archive.addfile(info, io.BytesIO(payload))
            os.chmod(temporary, 0o600)
            os.replace(temporary, output)
        finally:
            temporary.unlink(missing_ok=True)
        fcntl.flock(lock_stream.fileno(), fcntl.LOCK_UN)


def read_archive(archive_path: Path) -> tuple[dict, list[tarfile.TarInfo]]:
    if archive_path.is_symlink() or not archive_path.is_file():
        raise ValueError("backup archive must be a regular file, not a symlink")
    with tarfile.open(archive_path, "r:gz") as archive:
        members = archive.getmembers()
        names: set[str] = set()
        manifest_member = None
        for member in members:
            if member.name == MANIFEST:
                if manifest_member is not None or not member.isfile():
                    raise ValueError("invalid backup manifest entry")
                manifest_member = member
                continue
            name = safe_relative(member.name.rstrip("/"))
            if name in names:
                raise ValueError(f"duplicate archive path: {name}")
            names.add(name)
            if not (member.isfile() or member.isdir()):
                raise ValueError(f"unsupported archive entry type: {name}")
        if manifest_member is None:
            raise ValueError("backup manifest is missing")
        stream = archive.extractfile(manifest_member)
        if stream is None:
            raise ValueError("backup manifest cannot be read")
        manifest = json.load(stream)
        if manifest.get("format_version") != FORMAT_VERSION or not isinstance(manifest.get("files"), dict):
            raise ValueError("unsupported backup format")
        for member in members:
            if member.isfile() and member.name != MANIFEST:
                expected = manifest["files"].get(member.name)
                stream = archive.extractfile(member)
                if expected is None or stream is None:
                    raise ValueError(f"manifest does not cover archive file: {member.name}")
                digest = hashlib.sha256(stream.read()).hexdigest()
                if digest != expected:
                    raise ValueError(f"checksum mismatch: {member.name}")
        if set(manifest["files"]) != {m.name for m in members if m.isfile() and m.name != MANIFEST}:
            raise ValueError("manifest and archive file list differ")
        member_types = {m.name.rstrip("/"): m for m in members if m.name != MANIFEST}
        if ".env" not in member_types or not member_types[".env"].isfile():
            raise ValueError("backup is missing the .env configuration file")
        for required in ("var", "log"):
            if required not in member_types or not member_types[required].isdir():
                raise ValueError(f"backup is missing required directory: {required}")
        return manifest, members


def verify(archive_path: Path) -> None:
    manifest, _ = read_archive(archive_path)
    print(f"Backup verified: format {FORMAT_VERSION}, {len(manifest['files'])} files, version {manifest.get('application_version', 'unknown')}")


def restore(archive_path: Path, target: Path) -> None:
    manifest, _ = read_archive(archive_path)
    if target.is_symlink() or not target.is_dir():
        raise ValueError("restore target must be an existing real directory")
    if any(target.iterdir()):
        raise ValueError("restore target must be empty; restore never overwrites existing data")
    with tempfile.TemporaryDirectory(prefix="docker-watchdog-restore-", dir=target.parent) as temp:
        stage = Path(temp)
        with tarfile.open(archive_path, "r:gz") as archive:
            for member in archive.getmembers():
                if member.name == MANIFEST:
                    continue
                name = safe_relative(member.name.rstrip("/"))
                destination = stage.joinpath(*PurePosixPath(name).parts)
                if member.isdir():
                    destination.mkdir(mode=member.mode & 0o700, parents=True, exist_ok=True)
                else:
                    destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                    source = archive.extractfile(member)
                    if source is None:
                        raise ValueError(f"cannot read archive member: {name}")
                    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
                    fd = os.open(destination, flags, member.mode & 0o600)
                    with os.fdopen(fd, "wb") as output:
                        shutil.copyfileobj(source, output)
                    os.chmod(destination, member.mode & 0o600)
        for name in (".env", "var", "log"):
            source = stage / name
            if not source.exists():
                raise ValueError(f"backup is missing required path: {name}")
            os.replace(source, target / name)
        # Re-validate the restored tree and ownership permissions.
        validate_source(target)
        os.chmod(target / ".env", 0o600)
        for directory in (target / "var", target / "var" / "states", target / "var" / "maintenance"):
            if directory.exists() and directory.is_dir() and not directory.is_symlink():
                os.chmod(directory, 0o700)
        for path in (target / "log",):
            os.chmod(path, 0o750)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    create = sub.add_parser("backup")
    create.add_argument("--root", type=Path, required=True)
    create.add_argument("--output", type=Path, required=True)
    check = sub.add_parser("verify")
    check.add_argument("--archive", type=Path, required=True)
    recover = sub.add_parser("restore")
    recover.add_argument("--archive", type=Path, required=True)
    recover.add_argument("--target", type=Path, required=True)
    args = parser.parse_args()
    try:
        if args.command == "backup":
            backup(args.root, args.output)
            print(f"Backup created: {args.output}")
        elif args.command == "verify":
            verify(args.archive)
        else:
            restore(args.archive, args.target)
            print(f"Backup restored into empty directory: {args.target}")
    except (OSError, ValueError, tarfile.TarError, json.JSONDecodeError) as exc:
        return fail(str(exc))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
