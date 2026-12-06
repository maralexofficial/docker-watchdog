#!/usr/bin/env bash

watchdog_monitor_container() {
  local id="$1" name current previous restart_label event_timestamp
  name="$(watchdog_docker_container_name "$id")"
  if [[ -z "$name" ]]; then
    watchdog_log_error "Could not inspect container $id"
    ((UNKNOWN_COUNT += 1))
    return 0
  fi

  if [[ -n "$CONTAINER_NAMES" ]]; then CONTAINER_NAMES+=$'\n'; fi
  CONTAINER_NAMES+="- $name"

  if watchdog_watchtower_maintenance_active "$name"; then
    watchdog_report_maintenance_observe "$name" true || watchdog_log_error "Could not record Watchtower maintenance start for $name."
    watchdog_log_info "MAINTENANCE: $name is being updated by Watchtower; recovery is suppressed."
    ((MAINTENANCE_COUNT += 1))
    return 0
  fi
  watchdog_report_maintenance_observe "$name" false || watchdog_log_error "Could not record Watchtower maintenance end for $name."

  current="$(watchdog_docker_container_state "$id")"
  previous="$(watchdog_state_get "$name" 2>/dev/null || true)"
  if [[ "$current" == "unknown" || "$current" == "starting" ]]; then
    watchdog_log_info "$name: state is $current; skipping."
    ((UNKNOWN_COUNT += 1))
    return 0
  fi

  if [[ "$current" == "down" ]]; then
    if [[ "$previous" != "down" ]]; then
      event_timestamp="$(date +%s)"
      watchdog_state_set "report-down:$name" "$event_timestamp" || watchdog_log_error "Could not persist downtime start for $name."
      watchdog_report_record down "$name" "$event_timestamp" 0 || watchdog_log_error "Could not record downtime event for $name."
      watchdog_log_info "ALERT: $name is down."
      watchdog_emit_event container_down "$name" "" "$NTFY_PRIORITY" "$NTFY_TAGS" || true
      if ! watchdog_state_set "$name" "down"; then
        watchdog_log_error "Could not save state for $name"
        ((UNKNOWN_COUNT += 1))
        return 0
      fi
    fi

    restart_label="$(watchdog_docker_container_label "$id" "$WATCHDOG_RESTART_LABEL")"
    if [[ "$restart_label" != "true" ]]; then
      watchdog_log_info "Automatic restart disabled for $name."
      ((DOWN_COUNT += 1))
      return 0
    fi

    watchdog_recover_container "$id" "$name"
    return 0
  fi

  if [[ "$current" == "up" ]]; then
    watchdog_log_info "OK: $name is running."
    ((UP_COUNT += 1))
    if [[ "$previous" == "down" ]]; then
      watchdog_log_info "RECOVERED: $name is running again."
      watchdog_emit_event container_recovered "$name" "" "3" "white_check_mark" || true
      watchdog_report_record_recovery "$name" "$(date +%s)" || watchdog_log_error "Could not record recovery for $name."
    elif [[ -z "$previous" ]]; then
      watchdog_log_info "INITIALIZED: $name is running."
    fi
    if ! watchdog_state_set "$name" "up"; then watchdog_log_error "Could not save state for $name"; fi
    if ! watchdog_recovery_reset "$name"; then watchdog_log_error "Could not reset recovery state for $name"; fi
    watchdog_state_remove "recovery-exhausted:$name" || true
  fi
}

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

watchdog_monitor_containers() {
  local container_ids id container_count
  container_ids="$(watchdog_docker_list_monitored "$WATCHDOG_LABEL")" || {
    watchdog_error "Could not list Docker containers."
    return 1
  }
  UP_COUNT=0
  DOWN_COUNT=0
  UNKNOWN_COUNT=0
  MAINTENANCE_COUNT=0
  RESTART_ATTEMPT_COUNT=0
  RESTART_EXHAUSTED_COUNT=0
  CONTAINER_NAMES=""

  if [[ -z "$container_ids" ]]; then
    watchdog_log_info "No containers with ${WATCHDOG_LABEL}=true found."
    return 0
  fi

  container_count="$(printf '%s\n' "$container_ids" | wc -l | tr -d ' ')"
  watchdog_log_info "Checking $container_count monitored container(s)."
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    watchdog_monitor_container "$id"
  done <<< "$container_ids"
}
