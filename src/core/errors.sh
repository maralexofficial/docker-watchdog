#!/usr/bin/env bash

watchdog_error() {
  WATCHDOG_ERROR_REPORTED=1
  if [[ "${WATCHDOG_LOG_ENABLED:-true}" != true ]]; then
    printf '[ERROR] %s\n' "$*" >&2
  elif declare -F watchdog_log_error >/dev/null 2>&1; then
    watchdog_log_error "$@" || true
  else
    printf '[ERROR] %s\n' "$*" >&2
  fi
}

watchdog_fail() {
  local exit_code="${1:-1}"
  shift || true
  watchdog_error "$@"
  return "$exit_code"
}

watchdog_error_trap() {
  local exit_code="$1" line="$2"
  trap - ERR

  if [[ "${WATCHDOG_ERROR_REPORTED:-0}" == 1 ]]; then
    WATCHDOG_ERROR_REPORTED=0
  else
    watchdog_error "Unexpected command failure (exit code $exit_code, line $line)."
  fi
  return "$exit_code"
}

watchdog_install_error_trap() {
  trap 'watchdog_error_trap "$?" "${BASH_LINENO[0]:-0}"' ERR
}
