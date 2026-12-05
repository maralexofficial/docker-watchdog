#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
source "$ROOT/src/core/logger.sh"
source "$ROOT/src/core/errors.sh"
source "$ROOT/src/core/state.sh"
source "$ROOT/src/core/recovery.sh"
export WATCHDOG_STATE_DIR="$TEMP_DIR/states"
export WATCHDOG_LOG_FILE="$TEMP_DIR/watchdog.log"
export WATCHDOG_RESTART_MAX_ATTEMPTS=2
export WATCHDOG_RESTART_COOLDOWN=60
mkdir -p "$WATCHDOG_STATE_DIR"

watchdog_recovery_should_attempt "api" 1000
watchdog_recovery_record_attempt "api" 1000
watchdog_recovery_read "api"
[[ "$RECOVERY_ATTEMPTS" -eq 1 && "$RECOVERY_LAST_ATTEMPT" -eq 1000 ]]
if watchdog_recovery_should_attempt "api" 1059; then
  printf 'FAIL: recovery cooldown was ignored\n' >&2
  exit 1
fi
watchdog_recovery_should_attempt "api" 1060
watchdog_recovery_record_attempt "api" 1060
if watchdog_recovery_should_attempt "api" 1120; then
  printf 'FAIL: maximum attempts were ignored\n' >&2
  exit 1
fi
watchdog_recovery_reset "api"
watchdog_recovery_should_attempt "api" 1120
printf 'PASS: bounded recovery attempts, cooldown and reset\n'
