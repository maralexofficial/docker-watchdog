#!/usr/bin/env bash

watchdog_log_level_value() {
  case "${1:-INFO}" in
    DEBUG) printf '0' ;;
    INFO) printf '1' ;;
    WARN|WARNING) printf '2' ;;
    ERROR) printf '3' ;;
    *) return 1 ;;
  esac
}

watchdog_log() {
  [[ "${WATCHDOG_LOG_ENABLED:-true}" == true ]] || return 0
  local level="INFO"
  if [[ "${1:-}" =~ ^(DEBUG|INFO|WARN|ERROR)$ ]]; then level="$1"; shift; fi
  local configured_value message_value message timestamp log_dir
  configured_value="$(watchdog_log_level_value "${WATCHDOG_LOG_LEVEL:-INFO}")" || {
    printf '[ERROR] Invalid WATCHDOG_LOG_LEVEL.\n' >&2; return 1;
  }
  message_value="$(watchdog_log_level_value "$level")" || return 1
  (( message_value >= configured_value )) || return 0
  timestamp="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date '+%Y-%m-%d %H:%M:%S')" || return 1
  message="[$timestamp] [$level] $*"
  case "$level" in ERROR|WARN) printf '%s\n' "$message" >&2 ;; *) printf '%s\n' "$message" ;; esac
  [[ -n "${WATCHDOG_LOG_FILE:-}" ]] || return 0
  log_dir="$(dirname -- "$WATCHDOG_LOG_FILE")" || return 1
  mkdir -p -- "$log_dir" && chmod 0750 -- "$log_dir" || { printf '[WARN] Cannot prepare log directory: %s\n' "$log_dir" >&2; return 1; }
  printf '%s\n' "$message" >> "$WATCHDOG_LOG_FILE" || { printf '[WARN] Cannot write to log file: %s\n' "$WATCHDOG_LOG_FILE" >&2; return 1; }
}
watchdog_log_debug() { watchdog_log DEBUG "$@"; }
watchdog_log_info() { watchdog_log INFO "$@"; }
watchdog_log_warn() { watchdog_log WARN "$@"; }
watchdog_log_error() { watchdog_log ERROR "$@"; }

watchdog_monitoring_log() {
  local level="$1" message="$2" timestamp log_dir
  [[ "${MONITORING_LOG_ENABLED:-true}" == true && -n "${MONITORING_LOG_FILE:-}" ]] || return 0
  timestamp="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date '+%Y-%m-%d %H:%M:%S')" || return 1
  log_dir="$(dirname -- "$MONITORING_LOG_FILE")" || return 1
  mkdir -p -- "$log_dir" && chmod 0750 -- "$log_dir" || return 1
  printf '[%s] [%s] %s\n' "$timestamp" "$level" "$message" >> "$MONITORING_LOG_FILE"
}
