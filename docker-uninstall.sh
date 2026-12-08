#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
export DOCKER_WATCHDOG_UNINSTALL_MODE=docker
exec bash "$SCRIPT_DIR/uninstall.sh" "$@"
