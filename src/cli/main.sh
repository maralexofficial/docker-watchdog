#!/usr/bin/env bash
watchdog_cli() {
  local command_name="${1:-help}"
  shift || true
  case "$command_name" in
    broker-install)\n      [[ "$(id -u)" -eq 0 ]] || { watchdog_cli_error "Broker installation requires root. Run: sudo docker-watchdog broker-install"; return 1; }\n      [[ -x "$WATCHDOG_ROOT/scripts/install-broker.sh" ]] || { watchdog_cli_error "Broker installer is missing from this installation."; return 1; }\n      DOCKER_WATCHDOG_INSTALL_DIR="$WATCHDOG_ROOT" "$WATCHDOG_ROOT/scripts/install-broker.sh" ;;\n    check|notify-test|report-test|status|version|help|-h|--help)
      watchdog_check_dependencies "$command_name" || return 1
      watchdog_command "$command_name" "$@" ;;
    *) watchdog_cli_error "Unknown command: $command_name"; watchdog_command help; return 2 ;;
  esac
}
