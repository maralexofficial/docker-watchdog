#!/usr/bin/env bash

watchdog_notifications_enabled() {
  [[ "${NTFY_ENABLED:-false}" == true || "${SMTP_ENABLED:-false}" == true ]]
}

watchdog_report_is_due() {
  local report_date="${1:-}" report_time="${2:-}" threshold
  watchdog_notifications_enabled || return 1
  if [[ -z "$report_date" ]]; then
    report_date="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date '+%Y-%m-%d')" || return 1
  fi
  if [[ -z "$report_time" ]]; then
    report_time="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date '+%H%M')" || return 1
  fi
  threshold="${WATCHDOG_DAILY_REPORT_TIME//:/}"
  [[ "$report_time" =~ ^[0-9]{4}$ && "$threshold" =~ ^[0-9]{4}$ ]] || return 1
  (( 10#$report_time >= 10#$threshold )) || return 1
  local last_report_date
  last_report_date="$(watchdog_state_get "daily-report" 2>/dev/null || true)"
  [[ "$last_report_date" != "$report_date" ]]
}

watchdog_report_mark_sent() {
  watchdog_state_set "daily-report" "$1"
}
