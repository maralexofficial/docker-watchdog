#!/usr/bin/env bash

watchdog_error() {
  watchdog_log_error "$@" || printf 'ERROR: %s\n' "$*" >&2
}
watchdog_fail() {
  local exit_code="${1:-1}"
  shift || true
  watchdog_error "$@"
  return "$exit_code"
}
watchdog_error_trap() {
  local exit_code="$1" command="$2" line="$3"
  trap - ERR
  watchdog_error "Unhandled command failure (exit $exit_code) at line $line: $command"
  return "$exit_code"
}
watchdog_install_error_trap() {
  trap 'watchdog_error_trap "$?" "$BASH_COMMAND" "${BASH_LINENO[0]:-0}"' ERR
}
