#!/usr/bin/env bash
watchdog_cli() {
  local command_name="${1:-help}"
  shift || true
  case "$command_name" in
    broker-install)
      [[ "$(id -u)" -eq 0 ]] || { watchdog_cli_error "Broker installation requires root. Run: sudo docker-watchdog broker-install"; return 1; }
      [[ -f "$WATCHDOG_ROOT/scripts/install-broker.sh" && ! -L "$WATCHDOG_ROOT/scripts/install-broker.sh" ]] || { watchdog_cli_error "Broker installer is missing from this installation."; return 1; }
      DOCKER_WATCHDOG_INSTALL_DIR="$WATCHDOG_ROOT" bash "$WATCHDOG_ROOT/scripts/install-broker.sh" ;;
    broker-uninstall)
      [[ "$(id -u)" -eq 0 ]] || { watchdog_cli_error "Broker removal requires root. Run: sudo docker-watchdog broker-uninstall"; return 1; }
      [[ -f "$WATCHDOG_ROOT/scripts/uninstall-broker.sh" && ! -L "$WATCHDOG_ROOT/scripts/uninstall-broker.sh" ]] || { watchdog_cli_error "Broker uninstaller is missing from this installation."; return 1; }
      bash "$WATCHDOG_ROOT/scripts/uninstall-broker.sh" ;;
    check|notify-test|report-test|status|version|help|-h|--help)
      watchdog_check_dependencies "$command_name" || return 1
      watchdog_command "$command_name" "$@" ;;
    *) watchdog_cli_error "Unknown command: $command_name"; watchdog_command help; return 2 ;;
  esac
}
