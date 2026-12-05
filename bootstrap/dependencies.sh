#!/usr/bin/env bash
watchdog_require_command() {
  command -v "$1" >/dev/null 2>&1 || { printf 'ERROR: Required command not found: %s\n' "$1" >&2; return 1; }
}
watchdog_check_dependencies() {
  local item
  for item in bash readlink date flock; do watchdog_require_command "$item" || return 1; done
  if [[ "${1:-}" == check ]]; then watchdog_require_command docker || return 1; fi
}
