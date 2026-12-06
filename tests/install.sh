#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

INSTALL_DIR="$TEMP_DIR/opt/docker-watchdog"
BIN_DIR="$TEMP_DIR/usr/local/bin"

DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" \
DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" \
  bash "$ROOT/install.sh" >"$TEMP_DIR/first-install.log"

[[ -x "$INSTALL_DIR/docker-watchdog" ]] || { echo "FAIL: CLI was not installed" >&2; exit 1; }
[[ -f "$INSTALL_DIR/.env" ]] || { echo "FAIL: configuration was not created" >&2; exit 1; }
[[ "$(stat -c '%a' "$INSTALL_DIR/.env")" == "600" ]] || { echo "FAIL: configuration permissions are not 0600" >&2; exit 1; }
[[ "$(readlink "$BIN_DIR/docker-watchdog")" == "$INSTALL_DIR/docker-watchdog" ]] || { echo "FAIL: global command symlink is incorrect" >&2; exit 1; }
[[ "$("$BIN_DIR/docker-watchdog" version)" == "$(<"$ROOT/VERSION")" ]] || { echo "FAIL: installed CLI version is incorrect" >&2; exit 1; }

printf 'NTFY_TOKEN=preserve-this-value\n' > "$INSTALL_DIR/.env"
chmod 0600 "$INSTALL_DIR/.env"

DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" \
DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" \
  bash "$ROOT/install.sh" >"$TEMP_DIR/second-install.log"

grep -q '^NTFY_TOKEN=preserve-this-value$' "$INSTALL_DIR/.env" || { echo "FAIL: existing configuration was overwritten" >&2; exit 1; }
grep -q 'Existing configuration preserved' "$TEMP_DIR/second-install.log" || { echo "FAIL: installer did not report configuration preservation" >&2; exit 1; }

echo "PASS: one-command installer setup, permissions, symlink and configuration preservation"
