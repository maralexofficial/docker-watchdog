#!/usr/bin/env bash

watchdog_lock_acquire() {
  if [[ -n "${WATCHDOG_LOCK_FD:-}" ]]; then return 0; fi
  if [[ -z "${WATCHDOG_LOCK_FILE:-}" ]]; then
    watchdog_error "WATCHDOG_LOCK_FILE is not configured."
    return 1
  fi
  local lock_dir
  lock_dir="$(dirname -- "$WATCHDOG_LOCK_FILE")" || return 1
  if ! mkdir -p -- "$lock_dir"; then
    watchdog_error "Cannot create lock directory: $lock_dir"
    return 1
  fi
  if ! exec {WATCHDOG_LOCK_FD}>"$WATCHDOG_LOCK_FILE"; then
    watchdog_error "Cannot open lock file: $WATCHDOG_LOCK_FILE"
    unset WATCHDOG_LOCK_FD
    return 1
  fi
  if ! flock -n "$WATCHDOG_LOCK_FD"; then
    exec {WATCHDOG_LOCK_FD}>&-
    unset WATCHDOG_LOCK_FD
    return 75
  fi
  return 0
}
watchdog_lock_release() {
  [[ -n "${WATCHDOG_LOCK_FD:-}" ]] || return 0
  flock -u "$WATCHDOG_LOCK_FD" 2>/dev/null || true
  exec {WATCHDOG_LOCK_FD}>&-
  unset WATCHDOG_LOCK_FD
}
