#!/usr/bin/env bash

watchdog_recovery_read() {
  local raw
  raw="$(watchdog_state_get "recovery:$1" 2>/dev/null || true)"
  if [[ "$raw" =~ ^([0-9]+):([0-9]+)$ ]]; then
    RECOVERY_ATTEMPTS="${BASH_REMATCH[1]}"
    RECOVERY_LAST_ATTEMPT="${BASH_REMATCH[2]}"
  else
    RECOVERY_ATTEMPTS=0
    RECOVERY_LAST_ATTEMPT=0
  fi
}

watchdog_recovery_should_attempt() {
  local container="$1" now="${2:-$(date +%s)}"
  watchdog_recovery_read "$container"
  (( RECOVERY_ATTEMPTS < WATCHDOG_RESTART_MAX_ATTEMPTS )) || return 1
  (( RECOVERY_LAST_ATTEMPT == 0 )) && return 0
  (( now >= RECOVERY_LAST_ATTEMPT + WATCHDOG_RESTART_COOLDOWN ))
}

watchdog_recovery_record_attempt() {
  local container="$1" now="${2:-$(date +%s)}" attempts
  watchdog_recovery_read "$container"
  attempts=$((RECOVERY_ATTEMPTS + 1))
  watchdog_state_set "recovery:$container" "$attempts:$now"
}

watchdog_recovery_reset() {
  watchdog_state_remove "recovery:$1"
}
