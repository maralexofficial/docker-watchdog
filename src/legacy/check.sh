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
notify() { watchdog_notify "$1" "$2" "${3:-$NTFY_PRIORITY}" "${4:-$NTFY_TAGS}"; }

if ! watchdog_docker_require; then
  watchdog_error "Docker command is unavailable."
  exit 1
fi
if ! command -v flock >/dev/null 2>&1 || ! command -v date >/dev/null 2>&1; then
  watchdog_error "Required command flock or date is unavailable."
  exit 1
fi
if ! mkdir -p "$WATCHDOG_STATE_DIR" "$WATCHDOG_MAINTENANCE_DIR"; then
  watchdog_error "Cannot create watchdog runtime directories."
  exit 1
fi
chmod 700 "$WATCHDOG_STATE_DIR"

if watchdog_lock_acquire; then
  trap watchdog_lock_release EXIT
else
  lock_status=$?
  if [[ "$lock_status" -eq 75 ]]; then
    log "Another watchdog instance is already running."
    exit 0
  fi
  watchdog_error "Could not acquire process lock."
  exit 1
fi
if ! watchdog_docker_daemon_available; then
  watchdog_error "Docker daemon is unavailable."
  exit 1
fi

get_state() { watchdog_docker_container_state "$1"; }
get_name() { watchdog_docker_container_name "$1"; }
get_label() { watchdog_docker_container_label "$1" "$2"; }
set_state() { watchdog_state_set "$1" "$2"; }

log "Watchdog check started."
container_ids="$(watchdog_docker_list_monitored "$WATCHDOG_LABEL")" || {
  log "ERROR: Could not list Docker containers."
  exit 1
}
UP_COUNT=0
DOWN_COUNT=0
UNKNOWN_COUNT=0
MAINTENANCE_COUNT=0
RESTART_ATTEMPT_COUNT=0
RESTART_EXHAUSTED_COUNT=0

if [[ -z "$container_ids" ]]; then
  log "No containers with ${WATCHDOG_LABEL}=true found."
else
  container_count="$(printf '%s\n' "$container_ids" | wc -l | tr -d ' ')"
  log "Checking $container_count monitored container(s)."
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    name="$(get_name "$id")"
    if [[ -z "$name" ]]; then
      log "ERROR: Could not inspect container $id"
      ((UNKNOWN_COUNT += 1))
      continue
    fi
    if watchdog_watchtower_maintenance_active "$name"; then
      log "MAINTENANCE: $name is being updated by Watchtower; recovery is suppressed."
      ((MAINTENANCE_COUNT += 1))
      continue
    fi

    current="$(get_state "$id")"
    previous="$(watchdog_state_get "$name" 2>/dev/null || true)"
    if [[ "$current" == "unknown" || "$current" == "starting" ]]; then
      log "$name: state is $current; skipping."
      ((UNKNOWN_COUNT += 1))
      continue
    fi

    if [[ "$current" == "down" ]]; then
      if [[ "$previous" != "down" ]]; then
        log "ALERT: $name is down."
        notify "Docker Alert: $name" "Container $name is DOWN on $(hostname)." "$NTFY_PRIORITY" "$NTFY_TAGS" || true
        if ! set_state "$name" "down"; then
          log "ERROR: Could not save state for $name"
          ((UNKNOWN_COUNT += 1))
          continue
        fi
      fi

      restart_label="$(get_label "$id" "$WATCHDOG_RESTART_LABEL")"
      if [[ "$restart_label" != "true" ]]; then
        log "Automatic restart disabled for $name."
        ((DOWN_COUNT += 1))
        continue
      fi

      watchdog_recovery_read "$name"
      if ! watchdog_recovery_should_attempt "$name"; then
        watchdog_recovery_read "$name"
        if (( RECOVERY_ATTEMPTS >= WATCHDOG_RESTART_MAX_ATTEMPTS )); then
          log "RECOVERY EXHAUSTED: $name reached $WATCHDOG_RESTART_MAX_ATTEMPTS attempts; automatic restarts are paused."
          ((RESTART_EXHAUSTED_COUNT += 1))
        else
          remaining=$((WATCHDOG_RESTART_COOLDOWN - ($(date +%s) - RECOVERY_LAST_ATTEMPT)))
          (( remaining < 0 )) && remaining=0
          log "RECOVERY WAIT: $name has $RECOVERY_ATTEMPTS/$WATCHDOG_RESTART_MAX_ATTEMPTS attempts; next attempt in approximately ${remaining}s."
        fi
        ((DOWN_COUNT += 1))
        continue
      fi

      attempt_number=$((RECOVERY_ATTEMPTS + 1))
      if ! watchdog_recovery_record_attempt "$name" "$(date +%s)"; then
        log "ERROR: Could not persist recovery attempt for $name; restart suppressed."
        ((UNKNOWN_COUNT += 1))
        continue
      fi
      log "Recovery attempt $attempt_number/$WATCHDOG_RESTART_MAX_ATTEMPTS for $name."
      ((RESTART_ATTEMPT_COUNT += 1))

      if watchdog_docker_restart "$id" >/dev/null 2>&1; then
        sleep 2
        current="$(get_state "$id")"
        if [[ "$current" == "up" ]]; then
          log "RECOVERED: $name is running again."
          notify "Docker Recovery: $name" "Container $name is UP again on $(hostname)." "3" "white_check_mark" || true
          if set_state "$name" "up" && watchdog_recovery_reset "$name"; then
            ((UP_COUNT += 1))
          else
            log "ERROR: Could not persist recovered state for $name"
            ((UNKNOWN_COUNT += 1))
          fi
        else
          log "ERROR: $name remains unavailable after recovery attempt $attempt_number."
          ((DOWN_COUNT += 1))
        fi
      else
        log "ERROR: Restart command failed for $name on attempt $attempt_number."
        ((DOWN_COUNT += 1))
      fi
      continue
    fi

    if [[ "$current" == "up" ]]; then
      log "OK: $name is running."
      ((UP_COUNT += 1))
      if [[ "$previous" == "down" ]]; then
        log "RECOVERED: $name is running again."
        notify "Docker Recovery: $name" "Container $name is UP again on $(hostname)." "3" "white_check_mark" || true
      elif [[ -z "$previous" ]]; then
        log "INITIALIZED: $name is running."
      fi
      if ! set_state "$name" "up"; then
        log "ERROR: Could not save state for $name"
      fi
      if ! watchdog_recovery_reset "$name"; then
        log "ERROR: Could not reset recovery state for $name"
      fi
    fi
  done <<< "$container_ids"
fi

log "Watchdog check completed: $UP_COUNT up, $DOWN_COUNT down, $UNKNOWN_COUNT unknown or starting, $MAINTENANCE_COUNT in Watchtower maintenance, $RESTART_ATTEMPT_COUNT restart attempt(s), $RESTART_EXHAUSTED_COUNT recovery limit(s) reached."
REPORT_DATE="$(TZ="$TIMEZONE" date '+%Y-%m-%d')"
REPORT_HOUR="$(TZ="$TIMEZONE" date '+%H%M')"
REPORT_STATE_FILE="$(watchdog_state_path "daily-report")"
LAST_REPORT_DATE=""
if [[ -f "$REPORT_STATE_FILE" ]]; then
  IFS= read -r LAST_REPORT_DATE < "$REPORT_STATE_FILE" || true
elif [[ -f "$WATCHDOG_STATE_DIR/daily-report.date" ]]; then
  IFS= read -r LAST_REPORT_DATE < "$WATCHDOG_STATE_DIR/daily-report.date" || true
fi
if [[ "$REPORT_HOUR" -ge 2000 && "$LAST_REPORT_DATE" != "$REPORT_DATE" ]]; then
  log "Sending daily status report."
  REPORT_MESSAGE="Server: $(hostname)
Date: $REPORT_DATE
Monitored: $((UP_COUNT + DOWN_COUNT + UNKNOWN_COUNT + MAINTENANCE_COUNT))
Running: $UP_COUNT
Down: $DOWN_COUNT
Unknown or starting: $UNKNOWN_COUNT
Watchtower maintenance: $MAINTENANCE_COUNT
Restart attempts: $RESTART_ATTEMPT_COUNT
Recovery limits reached: $RESTART_EXHAUSTED_COUNT"
  if notify "[Watchdog] Daily docker report" "$REPORT_MESSAGE" "3" "white_check_mark,calendar"; then
    if watchdog_state_set "daily-report" "$REPORT_DATE"; then
      log "Daily status report sent successfully."
    else
      log "ERROR: Could not save daily report date."
    fi
  else
    log "ERROR: Daily report failed; it will be retried."
  fi
fi
exit 0
