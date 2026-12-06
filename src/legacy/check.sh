#!/usr/bin/env bash
set -uo pipefail
umask 077
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

TIMEZONE="${WATCHDOG_TIMEZONE:-Europe/Berlin}"
WATCHDOG_LABEL="${WATCHDOG_LABEL:-watchdog.enable}"
WATCHDOG_RESTART_LABEL="${WATCHDOG_RESTART_LABEL:-watchdog.restart}"
WATCHDOG_STATE_DIR="${WATCHDOG_STATE_DIR:-${WATCHDOG_ROOT}/var/states}"
NTFY_PRIORITY="${NTFY_PRIORITY:-4}"
NTFY_TAGS="${NTFY_TAGS:-warning}"

log() { watchdog_log_info "$@"; }
notify_event() { watchdog_emit_event "$@"; }

if ! watchdog_docker_require; then watchdog_error "Docker command is unavailable."; exit 1; fi
if ! command -v flock >/dev/null 2>&1 || ! command -v date >/dev/null 2>&1; then
  watchdog_error "Required command flock or date is unavailable."; exit 1
fi
if ! mkdir -p "$WATCHDOG_STATE_DIR" "$WATCHDOG_MAINTENANCE_DIR"; then
  watchdog_error "Cannot create watchdog runtime directories."; exit 1
fi
chmod 700 "$WATCHDOG_STATE_DIR"
if watchdog_lock_acquire; then
  trap watchdog_lock_release EXIT
else
  lock_status=$?
  if [[ "$lock_status" -eq 75 ]]; then log "Another watchdog instance is already running."; exit 0; fi
  watchdog_error "Could not acquire process lock."; exit 1
fi
if ! watchdog_docker_daemon_available; then watchdog_error "Docker daemon is unavailable."; exit 1; fi

get_state() { watchdog_docker_container_state "$1"; }
get_name() { watchdog_docker_container_name "$1"; }
get_label() { watchdog_docker_container_label "$1" "$2"; }
set_state() { watchdog_state_set "$1" "$2"; }

log "Watchdog check started."
container_ids="$(watchdog_docker_list_monitored "$WATCHDOG_LABEL")" || { watchdog_error "Could not list Docker containers."; exit 1; }
UP_COUNT=0; DOWN_COUNT=0; UNKNOWN_COUNT=0; MAINTENANCE_COUNT=0
RESTART_ATTEMPT_COUNT=0; RESTART_EXHAUSTED_COUNT=0
CONTAINER_NAMES=""

if [[ -z "$container_ids" ]]; then
  log "No containers with ${WATCHDOG_LABEL}=true found."
else
  container_count="$(printf '%s\n' "$container_ids" | wc -l | tr -d ' ')"
  log "Checking $container_count monitored container(s)."
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    name="$(get_name "$id")"
    if [[ -z "$name" ]]; then
      watchdog_log_error "Could not inspect container $id"; ((UNKNOWN_COUNT += 1)); continue
    fi
    if [[ -n "$CONTAINER_NAMES" ]]; then CONTAINER_NAMES+=$'\n'; fi
    CONTAINER_NAMES+="- $name"
    if watchdog_watchtower_maintenance_active "$name"; then
      watchdog_report_maintenance_observe "$name" true || watchdog_log_error "Could not record Watchtower maintenance start for $name."
      log "MAINTENANCE: $name is being updated by Watchtower; recovery is suppressed."
      ((MAINTENANCE_COUNT += 1)); continue
    fi
    watchdog_report_maintenance_observe "$name" false || watchdog_log_error "Could not record Watchtower maintenance end for $name."

    current="$(get_state "$id")"
    previous="$(watchdog_state_get "$name" 2>/dev/null || true)"
    if [[ "$current" == "unknown" || "$current" == "starting" ]]; then
      log "$name: state is $current; skipping."; ((UNKNOWN_COUNT += 1)); continue
    fi

    if [[ "$current" == "down" ]]; then
      if [[ "$previous" != "down" ]]; then
        event_timestamp="$(date +%s)"
        watchdog_state_set "report-down:$name" "$event_timestamp" || watchdog_log_error "Could not persist downtime start for $name."
        watchdog_report_record down "$name" "$event_timestamp" 0 || watchdog_log_error "Could not record downtime event for $name."
        log "ALERT: $name is down."
        notify_event container_down "$name" "" "$NTFY_PRIORITY" "$NTFY_TAGS" || true
        if ! set_state "$name" "down"; then
          watchdog_log_error "Could not save state for $name"; ((UNKNOWN_COUNT += 1)); continue
        fi
      fi

      restart_label="$(get_label "$id" "$WATCHDOG_RESTART_LABEL")"
      if [[ "$restart_label" != "true" ]]; then
        log "Automatic restart disabled for $name."; ((DOWN_COUNT += 1)); continue
      fi

      watchdog_recovery_read "$name"
      if ! watchdog_recovery_should_attempt "$name"; then
        watchdog_recovery_read "$name"
        if (( RECOVERY_ATTEMPTS >= WATCHDOG_RESTART_MAX_ATTEMPTS )); then
          log "RECOVERY EXHAUSTED: $name reached $WATCHDOG_RESTART_MAX_ATTEMPTS attempts; automatic restarts are paused."
          if [[ "$(watchdog_state_get "recovery-exhausted:$name" 2>/dev/null || true)" != "sent" ]]; then
            notify_event recovery_exhausted "$name" "Attempts: $RECOVERY_ATTEMPTS/$WATCHDOG_RESTART_MAX_ATTEMPTS." "$NTFY_PRIORITY" "$NTFY_TAGS" || true
            watchdog_report_record recovery_exhausted "$name" "$(date +%s)" 0 || watchdog_log_error "Could not record recovery limit for $name."
            watchdog_state_set "recovery-exhausted:$name" "sent" || true
          fi
          ((RESTART_EXHAUSTED_COUNT += 1))
        else
          remaining=$((WATCHDOG_RESTART_COOLDOWN - ($(date +%s) - RECOVERY_LAST_ATTEMPT)))
          (( remaining < 0 )) && remaining=0
          log "RECOVERY WAIT: $name has $RECOVERY_ATTEMPTS/$WATCHDOG_RESTART_MAX_ATTEMPTS attempts; next attempt in approximately ${remaining}s."
        fi
        ((DOWN_COUNT += 1)); continue
      fi

      attempt_number=$((RECOVERY_ATTEMPTS + 1))
      if ! watchdog_recovery_record_attempt "$name" "$(date +%s)"; then
        watchdog_log_error "Could not persist recovery attempt for $name; restart suppressed."
        ((UNKNOWN_COUNT += 1)); continue
      fi
      log "Recovery attempt $attempt_number/$WATCHDOG_RESTART_MAX_ATTEMPTS for $name."
      notify_event restart_attempt "$name" "Attempt: $attempt_number/$WATCHDOG_RESTART_MAX_ATTEMPTS." "4" "warning" || true
      watchdog_report_record restart_attempt "$name" "$(date +%s)" 0 || watchdog_log_error "Could not record restart attempt for $name."
      ((RESTART_ATTEMPT_COUNT += 1))

      if watchdog_docker_restart "$id" >/dev/null 2>&1; then
        sleep 2
        current="$(get_state "$id")"
        if [[ "$current" == "up" ]]; then
          log "RECOVERED: $name is running again."
          notify_event container_recovered "$name" "" "3" "white_check_mark" || true
          watchdog_report_record_recovery "$name" "$(date +%s)" || watchdog_log_error "Could not record recovery for $name."
          if set_state "$name" "up" && watchdog_recovery_reset "$name"; then
            watchdog_state_remove "recovery-exhausted:$name" || true
            ((UP_COUNT += 1))
          else
            watchdog_log_error "Could not persist recovered state for $name"; ((UNKNOWN_COUNT += 1))
          fi
        else
          log "ERROR: $name remains unavailable after recovery attempt $attempt_number."
          notify_event restart_failed "$name" "Attempt: $attempt_number/$WATCHDOG_RESTART_MAX_ATTEMPTS. Current state: $current." "5" "x" || true
          watchdog_report_record restart_failed "$name" "$(date +%s)" 0 || watchdog_log_error "Could not record failed restart for $name."
          ((DOWN_COUNT += 1))
        fi
      else
        log "ERROR: Restart command failed for $name on attempt $attempt_number."
        notify_event restart_failed "$name" "Attempt: $attempt_number/$WATCHDOG_RESTART_MAX_ATTEMPTS. Docker restart command failed." "5" "x" || true
        watchdog_report_record restart_failed "$name" "$(date +%s)" 0 || watchdog_log_error "Could not record failed restart for $name."
        ((DOWN_COUNT += 1))
      fi
      continue
    fi

    if [[ "$current" == "up" ]]; then
      log "OK: $name is running."; ((UP_COUNT += 1))
      if [[ "$previous" == "down" ]]; then
        log "RECOVERED: $name is running again."
        notify_event container_recovered "$name" "" "3" "white_check_mark" || true
        watchdog_report_record_recovery "$name" "$(date +%s)" || watchdog_log_error "Could not record recovery for $name."
      elif [[ -z "$previous" ]]; then
        log "INITIALIZED: $name is running."
      fi
      if ! set_state "$name" "up"; then watchdog_log_error "Could not save state for $name"; fi
      if ! watchdog_recovery_reset "$name"; then watchdog_log_error "Could not reset recovery state for $name"; fi
      watchdog_state_remove "recovery-exhausted:$name" || true
    fi
  done <<< "$container_ids"
fi

log "Watchdog check completed: $UP_COUNT up, $DOWN_COUNT down, $UNKNOWN_COUNT unknown or starting, $MAINTENANCE_COUNT in Watchtower maintenance, $RESTART_ATTEMPT_COUNT restart attempt(s), $RESTART_EXHAUSTED_COUNT recovery limit(s) reached."
REPORT_DATE="$(TZ="$TIMEZONE" date '+%Y-%m-%d')"
REPORT_HOUR="$(TZ="$TIMEZONE" date '+%H%M')"
if watchdog_report_is_due "$REPORT_DATE" "$REPORT_HOUR"; then
  log "Writing daily status report."
  REPORT_MESSAGE="$(watchdog_report_build_message "$REPORT_DATE" "$CONTAINER_NAMES" "$((UP_COUNT + DOWN_COUNT + UNKNOWN_COUNT + MAINTENANCE_COUNT))" "$UP_COUNT" "$DOWN_COUNT" "$UNKNOWN_COUNT" "$MAINTENANCE_COUNT")" || {
    watchdog_log_error "Could not build daily report."
    exit 1
  }
  if notify_event daily_report "" "$REPORT_MESSAGE" "3" "white_check_mark,calendar"; then
    if watchdog_report_mark_sent "$REPORT_DATE"; then
      watchdog_report_cleanup || watchdog_log_warn "Could not clean up expired daily report history."
      log "Daily status report recorded successfully."
    else watchdog_log_error "Could not save daily report date."; fi
  else
    watchdog_log_error "Daily report output failed; it will be retried."
  fi
fi
exit 0
