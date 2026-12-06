#!/usr/bin/env bash

watchdog_send_daily_report_if_due() {
  local report_date report_hour report_message monitored_count
  report_date="$(TZ="$WATCHDOG_TIMEZONE" date '+%Y-%m-%d')"
  report_hour="$(TZ="$WATCHDOG_TIMEZONE" date '+%H%M')"
  watchdog_report_is_due "$report_date" "$report_hour" || return 0

  watchdog_log_info "Writing daily status report."
  monitored_count=$((UP_COUNT + DOWN_COUNT + UNKNOWN_COUNT + MAINTENANCE_COUNT))
  report_message="$(watchdog_report_build_message "$report_date" "$CONTAINER_NAMES" "$monitored_count" "$UP_COUNT" "$DOWN_COUNT" "$UNKNOWN_COUNT" "$MAINTENANCE_COUNT")" || {
    watchdog_log_error "Could not build daily report."
    return 1
  }

  if watchdog_emit_event daily_report "" "$report_message" "3" "white_check_mark,calendar"; then
    if watchdog_report_mark_sent "$report_date"; then
      watchdog_report_cleanup || watchdog_log_warn "Could not clean up expired daily report history."
      watchdog_log_info "Daily status report recorded successfully."
    else
      watchdog_log_error "Could not save daily report date."
      return 1
    fi
  else
    watchdog_log_error "Daily report output failed; it will be retried."
    return 1
  fi
}
