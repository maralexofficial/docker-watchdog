#!/usr/bin/env bash
watchdog_cli() {
  local command_name="${1:-help}"
  shift || true
  case "$command_name" in
    check|notify-test|ntfy-test|status|version|help|-h|--help)
      watchdog_check_dependencies "$command_name" || return 1
      watchdog_command "$command_name" "$@" ;;
    *) printf 'Unknown command: %s\n' "$command_name" >&2; watchdog_command help; return 2 ;;
  esac
}
