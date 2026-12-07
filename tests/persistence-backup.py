#!/usr/bin/env python3
"""Integration tests for persistent-data backup, verification and restore."""

from __future__ import annotations

import fcntl
import subprocess
import sys
import tempfile
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "persistence.py"


def call(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run([sys.executable, str(SCRIPT), *args], text=True, capture_output=True, check=False)


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="docker-watchdog-backup-") as temp:
        base = Path(temp)
        source = base / "source"
        (source / "var" / "states").mkdir(parents=True)
        (source / "var" / "maintenance").mkdir()
        (source / "var" / "reports").mkdir()
        (source / "log").mkdir()
        (source / ".env").write_text("NTFY_ENABLED=false\n", encoding="utf-8")
        (source / "VERSION").write_text("0.14.0\n", encoding="utf-8")
        (source / "var" / "states" / "watchtower.state").write_text("up\n", encoding="utf-8")
        (source / "var" / "reports" / "2026-12-07.tsv").write_text("down\t1\twatchtower\t0\n", encoding="utf-8")
        (source / "var" / "watchdog.lock").write_text("", encoding="utf-8")
        (source / "log" / "watchdog.log").write_text("test log\n", encoding="utf-8")
        archive = base / "backup.tar.gz"

        result = call("backup", "--root", str(source), "--output", str(archive))
        assert result.returncode == 0, result.stderr
        assert (archive.stat().st_mode & 0o777) == 0o600
        result = call("verify", "--archive", str(archive))
        assert result.returncode == 0, result.stderr

        restored = base / "restored"
        restored.mkdir()
        result = call("restore", "--archive", str(archive), "--target", str(restored))
        assert result.returncode == 0, result.stderr
        assert (restored / ".env").read_text(encoding="utf-8") == "NTFY_ENABLED=false\n"
        assert (restored / "var" / "states" / "watchtower.state").read_text(encoding="utf-8") == "up\n"
        assert (restored / "var" / "reports" / "2026-12-07.tsv").is_file()
        assert (restored / "log" / "watchdog.log").is_file()\n        assert (restored / "log" / "watchdog.log").stat().st_mode & 0o777 == 0o640
        assert not (restored / "var" / "watchdog.lock").exists()
        assert (restored / ".env").stat().st_mode & 0o777 == 0o600

        nonempty = base / "nonempty"
        nonempty.mkdir()
        (nonempty / "keep.txt").write_text("untouched", encoding="utf-8")
        result = call("restore", "--archive", str(archive), "--target", str(nonempty))
        assert result.returncode != 0 and "must be empty" in result.stderr
        assert (nonempty / "keep.txt").read_text(encoding="utf-8") == "untouched"

        # Backup must not race an active monitoring cycle.
        lock_path = source / "var" / "watchdog.lock"
        with lock_path.open("a+b") as lock:
            fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            blocked = base / "blocked.tar.gz"
            result = call("backup", "--root", str(source), "--output", str(blocked))
            assert result.returncode != 0 and "Watchdog is running" in result.stderr
            assert not blocked.exists()

        # Symlinks in persistent data are rejected rather than followed.
        (source / "var" / "states" / "unsafe").symlink_to(source / ".env")
        rejected = base / "rejected.tar.gz"
        result = call("backup", "--root", str(source), "--output", str(rejected))
        assert result.returncode != 0 and "refusing symlink" in result.stderr
        assert not rejected.exists()

    print("Persistent backup, verification, restore and safety tests passed.")


if __name__ == "__main__":
    main()
