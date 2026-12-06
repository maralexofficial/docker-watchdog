#!/usr/bin/env bash

watchdog_notify() {
  local title="$1" message="$2" priority="${3:-${NTFY_PRIORITY:-4}}" tags="${4:-${NTFY_TAGS:-warning}}" level="${5:-INFO}"
  local failed=0
  watchdog_monitoring_log "$level" "$message" || { watchdog_log_error "Could not write monitoring event log."; failed=1; }
  if [[ "${NTFY_ENABLED:-false}" == true ]]; then
    watchdog_ntfy_notify "$title" "$message" "$priority" "$tags" || { watchdog_log_error "ntfy notification delivery failed."; failed=1; }
  fi
  if [[ "${SMTP_ENABLED:-false}" == true ]]; then
    watchdog_smtp_notify "$title" "$message" || { watchdog_log_error "SMTP notification delivery failed."; failed=1; }
  fi
  return "$failed"
}
