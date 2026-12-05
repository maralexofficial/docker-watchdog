#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
BIN_DIR="${DOCKER_WATCHDOG_BIN_DIR:-/usr/local/bin}"
TARGET="$BIN_DIR/docker-watchdog"
SOURCE="$ROOT/docker-watchdog"

if [[ ! -x "$SOURCE" ]]; then
  printf 'ERROR: Executable not found: %s\n' "$SOURCE" >&2
  exit 1
fi
if ! mkdir -p -- "$BIN_DIR"; then
  printf 'ERROR: Cannot create command directory: %s\n' "$BIN_DIR" >&2
  exit 1
fi
if [[ -L "$TARGET" ]]; then
  EXISTING="$(readlink -f -- "$TARGET" 2>/dev/null || true)"
  if [[ "$EXISTING" == "$SOURCE" ]]; then
    printf 'docker-watchdog is already registered at %s\n' "$TARGET"
    exit 0
  fi
  printf 'ERROR: A different symlink already exists at %s\n' "$TARGET" >&2
  exit 1
fi
if [[ -e "$TARGET" ]]; then
  printf 'ERROR: Refusing to overwrite existing file: %s\n' "$TARGET" >&2
  exit 1
fi
ln -s -- "$SOURCE" "$TARGET"
printf 'Installed docker-watchdog at %s\n' "$TARGET"
printf 'Run: docker-watchdog help\n'
