#!/usr/bin/env bash
watchdog_cli() {
  local command_name="${1:-help}"
  shift || true
  case "$command_name" in
    check|notify-test|report-test|status|version|help|-h|--help)
      watchdog_check_dependencies "$command_name" || return 1
      watchdog_command "$command_name" "$@" ;;
    *) watchdog_cli_error "Unknown command: $command_name"; watchdog_command help; return 2 ;;
  esac
}
