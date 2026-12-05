#!/usr/bin/env bash
watchdog_log() {
  local message
  message="[$(TZ="$WATCHDOG_TIMEZONE" date '+%Y-%m-%d %H:%M:%S')] $*"
  printf '%s\n' "$message"
  if ! printf '%s\n' "$message" >> "$WATCHDOG_LOG_FILE"; then
    printf 'ERROR: Cannot write to %s\n' "$WATCHDOG_LOG_FILE" >&2
  fi
}
