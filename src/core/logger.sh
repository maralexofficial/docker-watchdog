#!/usr/bin/env bash

watchdog_log() {
  local level="INFO"
  if [[ "${1:-}" =~ ^(DEBUG|INFO|WARN|ERROR)$ ]]; then
    level="$1"
    shift
  fi

  local timestamp message
  timestamp="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date '+%Y-%m-%d %H:%M:%S')" || {
    printf '[ERROR] Could not generate log timestamp.\\n' >&2
    return 1
  }
  message="[$timestamp] [$level] $*"

  case "$level" in
    ERROR|WARN) printf '%s\\n' "$message" >&2 ;;
    *) printf '%s\\n' "$message" ;;
  esac

  if [[ -z "${WATCHDOG_LOG_FILE:-}" ]]; then
    printf '[WARN] Log file is not configured; message was not persisted.\\n' >&2
    return 1
  fi

  local log_dir
  log_dir="$(dirname -- "$WATCHDOG_LOG_FILE")" || return 1
  if ! mkdir -p -- "$log_dir"; then
    printf '[WARN] Cannot create log directory: %s\\n' "$log_dir" >&2
    return 1
  fi
  if ! printf '%s\\n' "$message" >> "$WATCHDOG_LOG_FILE"; then
    printf '[WARN] Cannot write to log file: %s\\n' "$WATCHDOG_LOG_FILE" >&2
    return 1
  fi
}

watchdog_log_info() { watchdog_log INFO "$@"; }
watchdog_log_warn() { watchdog_log WARN "$@"; }
watchdog_log_error() { watchdog_log ERROR "$@"; }
