#!/usr/bin/env bash

watchdog_application_check() {
  local lock_status
  local -a required_commands=(flock date)

  PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
  export PATH
  : "${WATCHDOG_TIMEZONE:=Europe/Berlin}"
  : "${WATCHDOG_LABEL:=watchdog.enable}"
  : "${WATCHDOG_RESTART_LABEL:=watchdog.restart}"
  : "${WATCHDOG_STATE_DIR:=$WATCHDOG_ROOT/var/states}"
  : "${NTFY_PRIORITY:=4}"
  : "${NTFY_TAGS:=warning}"

  watchdog_docker_require || {
    watchdog_error "Docker action broker is unavailable."
    return 1
  }
  local command_name
  for command_name in "${required_commands[@]}"; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
      watchdog_error "Required command $command_name is unavailable."
      return 1
    fi
  done

  if ! mkdir -p "$WATCHDOG_STATE_DIR" "$WATCHDOG_MAINTENANCE_DIR"; then
    watchdog_error "Cannot create watchdog runtime directories."
    return 1
  fi
  chmod 700 "$WATCHDOG_STATE_DIR" || {
    watchdog_error "Cannot secure watchdog state directory."
    return 1
  }

  if watchdog_lock_acquire; then
    trap watchdog_lock_release EXIT
  else
    lock_status=$?
    if [[ "$lock_status" -eq 75 ]]; then
      watchdog_log_info "Another watchdog instance is already running."
      return 0
    fi
    watchdog_error "Could not acquire process lock."
    return 1
  fi

  if ! watchdog_docker_daemon_available; then
    watchdog_error "Docker daemon is unavailable."
    return 1
  fi

  watchdog_log_info "Watchdog check started."
  watchdog_monitor_containers || return 1
  watchdog_log_info "Watchdog check completed: $UP_COUNT up, $DOWN_COUNT down, $UNKNOWN_COUNT unknown or starting, $MAINTENANCE_COUNT in Watchtower maintenance, $RESTART_ATTEMPT_COUNT restart attempt(s), $RESTART_EXHAUSTED_COUNT recovery limit(s) reached."
  watchdog_send_daily_report_if_due
}
