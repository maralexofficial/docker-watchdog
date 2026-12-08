#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
fail() { printf 'FAIL: %s\\n' "$1" >&2; exit 1; }

# The setup assistant must never create a deployment when invoked without root.
if [[ "$(id -u)" -ne 0 ]]; then
  if output="$(bash "$ROOT/docker-setup.sh" 2>&1)"; then
    fail "Docker setup unexpectedly succeeded without root privileges"
  fi
  [[ "$output" == *"Run this setup as root"* ]] || fail "non-root setup returned an unexpected error: $output"
  [[ ! -e /opt/docker-watchdog-container ]] || fail "non-root setup created the production install root"
  printf 'PASS: Docker setup rejects unprivileged execution without side effects\\n'
  exit 0
fi

# Root-run CI can validate input rejection before any host dependency or resource
# is touched. These cases intentionally stop before account/broker/Docker setup.
if output="$(WATCHDOG_CONTAINER_UID=invalid bash "$ROOT/docker-setup.sh" 2>&1)"; then
  fail "Docker setup accepted a non-numeric container UID"
fi
[[ "$output" == *"UID and GID must be numeric"* ]] || fail "invalid UID returned an unexpected error: $output"

if output="$(DOCKER_WATCHDOG_DOCKER_INSTALL_DIR=/ bash "$ROOT/docker-setup.sh" 2>&1)"; then
  fail "Docker setup accepted the filesystem root as its installation directory"
fi
[[ "$output" == *"Unsafe Docker installation path"* ]] || fail "unsafe install path returned an unexpected error: $output"

if output="$(WATCHDOG_CONTAINER_UID=999 bash "$ROOT/docker-setup.sh" 2>&1)"; then
  fail "Docker setup accepted a system-reserved container UID"
fi
[[ "$output" == *"UID must be between 1000 and 2147483647"* ]] || fail "reserved UID returned an unexpected error: $output"

printf 'PASS: Docker setup rejects invalid identity and unsafe paths before host changes\\n'
