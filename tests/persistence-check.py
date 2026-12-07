#!/usr/bin/env python3
"""Regression tests for the container persistent-mount preflight."""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "docker" / "persistence-check.py"


def run(root: Path, mountinfo: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(SCRIPT), "--root", str(root), "--mountinfo", str(mountinfo)],
        text=True,
        capture_output=True,
        check=False,
    )


def mount_line(target: Path, number: int) -> str:
    return f"{number} 1 0:{number} / {target} rw,relatime - ext4 /dev/test rw"


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="docker-watchdog-persistence-") as temp:
        base = Path(temp)
        root = base / "app"
        (root / "var").mkdir(parents=True)
        (root / "log").mkdir()
        (root / ".env").write_text("NTFY_ENABLED=false\n", encoding="utf-8")
        mountinfo = base / "mountinfo"
        targets = [root / ".env", root / "var", root / "log"]
        mountinfo.write_text("\n".join(mount_line(path, i + 10) for i, path in enumerate(targets)), encoding="utf-8")

        result = run(root, mountinfo)
        assert result.returncode == 0, result.stderr
        for child in ("states", "maintenance"):
            path = root / "var" / child
            assert path.is_dir() and not path.is_symlink()
            assert (path.stat().st_mode & 0o777) == 0o700

        # A missing mount must fail instead of allowing image-layer fallback.
        mountinfo.write_text("\n".join(mount_line(path, i + 10) for i, path in enumerate(targets[:2])), encoding="utf-8")
        result = run(root, mountinfo)
        assert result.returncode != 0 and "persistent mount is missing" in result.stderr

        # A symlinked data subdirectory must never be followed or repaired.
        mountinfo.write_text("\n".join(mount_line(path, i + 10) for i, path in enumerate(targets)), encoding="utf-8")
        states = root / "var" / "states"
        states.rmdir()
        outside = base / "outside"
        outside.mkdir()
        states.symlink_to(outside, target_is_directory=True)
        result = run(root, mountinfo)
        assert result.returncode != 0 and "not a real directory" in result.stderr
        assert list(outside.iterdir()) == []

    print("Persistent mount validation tests passed.")


if __name__ == "__main__":
    main()
