#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

source "$ROOT/src/core/logger.sh"
source "$ROOT/src/core/errors.sh"
source "$ROOT/src/core/state.sh"
source "$ROOT/src/core/recovery.sh"
source "$ROOT/src/core/recovery_workflow.sh"
source "$ROOT/src/core/container_monitor.sh"
source "$ROOT/src/core/daily_report.sh"

export WATCHDOG_STATE_DIR="$TEMP_DIR/states"
export WATCHDOG_LOG_FILE="$TEMP_DIR/watchdog.log"
export WATCHDOG_TIMEZONE=UTC
export WATCHDOG_RESTART_MAX_ATTEMPTS=2
export WATCHDOG_RESTART_COOLDOWN=60
export WATCHDOG_RESTART_LABEL=watchdog.restart
export WATCHDOG_LABEL=watchdog.enable
export WATCHDOG_MAINTENANCE_DIR="$TEMP_DIR/maintenance"
export WATCHDOG_MAINTENANCE_TIMEOUT=900
export NTFY_PRIORITY=4 NTFY_TAGS=warning
mkdir -p "$WATCHDOG_STATE_DIR" "$WATCHDOG_MAINTENANCE_DIR"
UP_COUNT=0 DOWN_COUNT=0 UNKNOWN_COUNT=0 MAINTENANCE_COUNT=0
RESTART_ATTEMPT_COUNT=0 RESTART_EXHAUSTED_COUNT=0 CONTAINER_NAMES=""

MOCK_NAME=web
MOCK_STATE=down
MOCK_RESTART_LABEL=true
MOCK_MAINTENANCE=false
MOCK_RESTARTS=0
MOCK_EVENTS=()
watchdog_docker_container_name() { printf '%s\n' "$MOCK_NAME"; }
watchdog_docker_container_state() { printf '%s\n' "$MOCK_STATE"; }
watchdog_docker_container_label() { printf '%s\n' "$MOCK_RESTART_LABEL"; }
watchdog_docker_restart() { ((MOCK_RESTARTS += 1)); MOCK_STATE=up; }
watchdog_watchtower_maintenance_active() { [[ "$MOCK_MAINTENANCE" == true ]]; }
watchdog_report_maintenance_observe() { return 0; }
watchdog_report_record() { return 0; }
watchdog_report_record_recovery() { return 0; }
watchdog_emit_event() { MOCK_EVENTS+=("$1:$2"); return 0; }
sleep() { :; }

# A down container with restart enabled is recovered and its state is persisted.
watchdog_monitor_container container-1
[[ "$MOCK_RESTARTS" -eq 1 ]] || { printf 'FAIL: eligible down container was not restarted\n' >&2; exit 1; }
[[ "$MOCK_STATE" == up && "$(watchdog_state_get web)" == up ]] || { printf 'FAIL: recovered container state was not persisted\n' >&2; exit 1; }
[[ "$RESTART_ATTEMPT_COUNT" -eq 1 && "$UP_COUNT" -eq 1 ]] || { printf 'FAIL: recovery counters are inconsistent\n' >&2; exit 1; }
[[ " ${MOCK_EVENTS[*]} " == *" restart_attempt:web "* && " ${MOCK_EVENTS[*]} " == *" container_recovered:web "* ]] || { printf 'FAIL: recovery events were not emitted\n' >&2; exit 1; }
printf 'PASS: container-down recovery and state transition\n'

# Watchtower maintenance must suppress recovery.
MOCK_STATE=down MOCK_MAINTENANCE=true MOCK_NAME=worker
watchdog_monitor_container container-2
[[ "$MOCK_RESTARTS" -eq 1 && "$MAINTENANCE_COUNT" -eq 1 ]] || { printf 'FAIL: Watchtower maintenance did not suppress recovery\n' >&2; exit 1; }
printf 'PASS: Watchtower maintenance suppresses recovery\n'

# A container without the restart label remains down without a Docker restart.
MOCK_MAINTENANCE=false MOCK_STATE=down MOCK_RESTART_LABEL=false MOCK_NAME=database
watchdog_monitor_container container-3
[[ "$MOCK_RESTARTS" -eq 1 && "$DOWN_COUNT" -eq 1 ]] || { printf 'FAIL: disabled automatic restart was ignored\n' >&2; exit 1; }
printf 'PASS: per-container restart policy\n'

# Reaching the configured attempt limit pauses automatic recovery.
MOCK_STATE=down MOCK_RESTART_LABEL=true MOCK_NAME=cache
watchdog_state_set cache down
watchdog_state_set recovery:cache "2:$(date +%s)"
watchdog_monitor_container container-4
[[ "$MOCK_RESTARTS" -eq 1 && "$RESTART_EXHAUSTED_COUNT" -eq 1 ]] || { printf 'FAIL: recovery attempt limit was not enforced\n' >&2; exit 1; }
printf 'PASS: recovery attempt limit and exhaustion event\n'

# Daily report orchestration sends once when due and marks the report only after delivery.
REPORT_SENT=false
watchdog_report_is_due() { [[ "$REPORT_SENT" == false ]]; }
watchdog_report_build_message() { printf 'daily report for %s' "$1"; }
watchdog_report_mark_sent() { REPORT_SENT=true; return 0; }
watchdog_report_cleanup() { return 0; }
watchdog_send_daily_report_if_due || { printf 'FAIL: due daily report failed\n' >&2; exit 1; }
[[ "$REPORT_SENT" == true && " ${MOCK_EVENTS[*]} " == *" daily_report: "* ]] || { printf 'FAIL: daily report was not delivered and marked\n' >&2; exit 1; }
printf 'PASS: daily report orchestration\n'

# Failed delivery must not mark the daily report as sent; a later check retries it.
REPORT_SENT=false
watchdog_emit_event() { return 1; }
if watchdog_send_daily_report_if_due >/dev/null 2>&1; then
  printf 'FAIL: failed daily report delivery returned success\n' >&2
  exit 1
fi
[[ "$REPORT_SENT" == false ]] || { printf 'FAIL: failed report delivery was marked as sent\n' >&2; exit 1; }
watchdog_emit_event() { MOCK_EVENTS+=("$1:$2"); return 0; }
watchdog_send_daily_report_if_due || { printf 'FAIL: daily report retry did not succeed\n' >&2; exit 1; }
[[ "$REPORT_SENT" == true ]] || { printf 'FAIL: successful report retry was not marked as sent\n' >&2; exit 1; }
printf 'PASS: failed daily report delivery remains retryable\n'
