#!/usr/bin/env bash
watchdog_require_command() {
  command -v "$1" >/dev/null 2>&1 || { if declare -F watchdog_error >/dev/null 2>&1; then watchdog_error "Required command not found: $1"; else printf '[ERROR] Required command not found: %s\n' "$1" >&2; fi; return 1; }
}
watchdog_check_dependencies() {
  local item
  for item in bash readlink date flock stat tr rm; do watchdog_require_command "$item" || return 1; done
  if [[ "${1:-}" == check ]]; then watchdog_require_command "${WATCHDOG_PYTHON_BIN:-python3}" || return 1; fi
  if [[ "${NTFY_ENABLED:-false}" == true || "${SMTP_ENABLED:-false}" == true ]]; then watchdog_require_command curl || return 1; fi
}
