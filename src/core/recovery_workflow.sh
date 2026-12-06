#!/usr/bin/env bash

watchdog_recover_container() {
  local id="$1" name="$2" attempt_number current remaining
  watchdog_recovery_read "$name"
  if ! watchdog_recovery_should_attempt "$name"; then
    watchdog_recovery_read "$name"
    if (( RECOVERY_ATTEMPTS >= WATCHDOG_RESTART_MAX_ATTEMPTS )); then
      watchdog_log_info "RECOVERY EXHAUSTED: $name reached $WATCHDOG_RESTART_MAX_ATTEMPTS attempts; automatic restarts are paused."
      if [[ "$(watchdog_state_get "recovery-exhausted:$name" 2>/dev/null || true)" != "sent" ]]; then
        watchdog_emit_event recovery_exhausted "$name" "Attempts: $RECOVERY_ATTEMPTS/$WATCHDOG_RESTART_MAX_ATTEMPTS." "$NTFY_PRIORITY" "$NTFY_TAGS" || true
        watchdog_report_record recovery_exhausted "$name" "$(date +%s)" 0 || watchdog_log_error "Could not record recovery limit for $name."
        watchdog_state_set "recovery-exhausted:$name" "sent" || true
      fi
      ((RESTART_EXHAUSTED_COUNT += 1))
    else
      remaining=$((WATCHDOG_RESTART_COOLDOWN - ($(date +%s) - RECOVERY_LAST_ATTEMPT)))
      (( remaining < 0 )) && remaining=0
      watchdog_log_info "RECOVERY WAIT: $name has $RECOVERY_ATTEMPTS/$WATCHDOG_RESTART_MAX_ATTEMPTS attempts; next attempt in approximately ${remaining}s."
    fi
    ((DOWN_COUNT += 1))
    return 0
  fi

  attempt_number=$((RECOVERY_ATTEMPTS + 1))
  if ! watchdog_recovery_record_attempt "$name" "$(date +%s)"; then
    watchdog_log_error "Could not persist recovery attempt for $name; restart suppressed."
    ((UNKNOWN_COUNT += 1))
    return 0
  fi
  watchdog_log_info "Recovery attempt $attempt_number/$WATCHDOG_RESTART_MAX_ATTEMPTS for $name."
  watchdog_emit_event restart_attempt "$name" "Attempt: $attempt_number/$WATCHDOG_RESTART_MAX_ATTEMPTS." "4" "warning" || true
  watchdog_report_record restart_attempt "$name" "$(date +%s)" 0 || watchdog_log_error "Could not record restart attempt for $name."
  ((RESTART_ATTEMPT_COUNT += 1))

  if watchdog_docker_restart "$id" >/dev/null 2>&1; then
    sleep 2
    current="$(watchdog_docker_container_state "$id")"
    if [[ "$current" == "up" ]]; then
      watchdog_log_info "RECOVERED: $name is running again."
      watchdog_emit_event container_recovered "$name" "" "3" "white_check_mark" || true
      watchdog_report_record_recovery "$name" "$(date +%s)" || watchdog_log_error "Could not record recovery for $name."
      if watchdog_state_set "$name" "up" && watchdog_recovery_reset "$name"; then
        watchdog_state_remove "recovery-exhausted:$name" || true
        ((UP_COUNT += 1))
      else
        watchdog_log_error "Could not persist recovered state for $name"
        ((UNKNOWN_COUNT += 1))
      fi
    else
      watchdog_log_info "ERROR: $name remains unavailable after recovery attempt $attempt_number."
      watchdog_emit_event restart_failed "$name" "Attempt: $attempt_number/$WATCHDOG_RESTART_MAX_ATTEMPTS. Current state: $current." "5" "x" || true
      watchdog_report_record restart_failed "$name" "$(date +%s)" 0 || watchdog_log_error "Could not record failed restart for $name."
      ((DOWN_COUNT += 1))
    fi
  else
    watchdog_log_info "ERROR: Restart command failed for $name on attempt $attempt_number."
    watchdog_emit_event restart_failed "$name" "Attempt: $attempt_number/$WATCHDOG_RESTART_MAX_ATTEMPTS. Docker restart command failed." "5" "x" || true
    watchdog_report_record restart_failed "$name" "$(date +%s)" 0 || watchdog_log_error "Could not record failed restart for $name."
    ((DOWN_COUNT += 1))
  fi
}

