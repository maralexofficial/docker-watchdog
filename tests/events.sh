#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
source "$ROOT/src/core/logger.sh"
source "$ROOT/src/core/notifications.sh"
source "$ROOT/src/core/message_templates.sh"
export WATCHDOG_TIMEZONE=UTC WATCHDOG_LOG_ENABLED=false WATCHDOG_LOG_FILE="$TEMP_DIR/watchdog.log" WATCHDOG_LOG_LEVEL=DEBUG
export MONITORING_LOG_ENABLED=true MONITORING_LOG_FILE="$TEMP_DIR/monitoring.log"
export NTFY_ENABLED=true SMTP_ENABLED=true NTFY_PRIORITY=4 NTFY_TAGS=warning
NTFY_CALLS=0 SMTP_CALLS=0
watchdog_ntfy_notify() { ((NTFY_CALLS += 1)); NTFY_TITLE="$1"; NTFY_MESSAGE="$2"; return 0; }
watchdog_smtp_notify() { ((SMTP_CALLS += 1)); SMTP_SUBJECT="$1"; SMTP_MESSAGE="$2"; return 0; }
watchdog_emit_event container_down "portainer"
[[ "$NTFY_CALLS" -eq 1 && "$SMTP_CALLS" -eq 1 ]] || { printf 'FAIL: event was not sent to every enabled integration\n' >&2; exit 1; }
[[ "$NTFY_TITLE" == "$SMTP_SUBJECT" ]] || { printf 'FAIL: ntfy and SMTP received different titles\\n' >&2; exit 1; }
[[ "$NTFY_MESSAGE" == "$SMTP_MESSAGE" ]] || { printf 'FAIL: ntfy and SMTP received different message bodies\n' >&2; exit 1; }
[[ "$NTFY_MESSAGE" == *'portainer'* ]] || { printf 'FAIL: rendered event omitted Docker container name\n' >&2; exit 1; }
grep -Fq "$NTFY_MESSAGE" "$MONITORING_LOG_FILE" || { printf 'FAIL: monitoring log did not contain the exact integration message\n' >&2; exit 1; }
[[ ! -e "$WATCHDOG_LOG_FILE" ]] || { printf 'FAIL: disabled application log was written\n' >&2; exit 1; }
printf 'PASS: shared event template, container name and identical ntfy/SMTP/monitoring-log body\n'
NTFY_ENABLED=false SMTP_ENABLED=false
watchdog_emit_event container_recovered "portainer"
grep -Fq 'portainer' "$MONITORING_LOG_FILE" || { printf 'FAIL: monitoring-log-only event was not recorded\n' >&2; exit 1; }
MONITORING_LOG_ENABLED=false
if watchdog_emit_event restart_attempt "api" "Attempt: 1/3."; then :; else printf 'FAIL: disabled outputs should not fail event emission\n' >&2; exit 1; fi
printf 'PASS: monitoring log works independently and all outputs can be disabled\n'
WATCHDOG_LOG_ENABLED=true WATCHDOG_LOG_LEVEL=WARN
watchdog_log_info "filtered info" >/dev/null
watchdog_log_error "persisted error" >/dev/null 2>&1
[[ ! -e "$WATCHDOG_LOG_FILE" ]] || ! grep -q 'filtered info' "$WATCHDOG_LOG_FILE" || { printf 'FAIL: application log level filtering\n' >&2; exit 1; }
grep -q 'persisted error' "$WATCHDOG_LOG_FILE" || { printf 'FAIL: application ERROR level was not persisted\n' >&2; exit 1; }
printf 'PASS: application log enable switch and level filtering\n'
