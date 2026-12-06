#!/usr/bin/env bash
watchdog_event_output_enabled() {
  [[ "${MONITORING_LOG_ENABLED:-true}" == true || "${NTFY_ENABLED:-false}" == true || "${SMTP_ENABLED:-false}" == true ]]
}
watchdog_notifications_enabled() { watchdog_event_output_enabled; }
watchdog_report_is_due() {
  local report_date="${1:-}" report_time="${2:-}" threshold
  watchdog_event_output_enabled || return 1
  [[ -n "$report_date" ]] || report_date="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date '+%Y-%m-%d')" || return 1
  [[ -n "$report_time" ]] || report_time="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date '+%H%M')" || return 1
  threshold="${WATCHDOG_DAILY_REPORT_TIME//:/}"
  [[ "$report_time" =~ ^[0-9]{4}$ && "$threshold" =~ ^[0-9]{4}$ ]] || return 1
  (( 10#$report_time >= 10#$threshold )) || return 1
  local last_report_date
  last_report_date="$(watchdog_state_get "daily-report" 2>/dev/null || true)"
  [[ "$last_report_date" != "$report_date" ]]
}
watchdog_report_mark_sent() { watchdog_state_set "daily-report" "$1"; }
