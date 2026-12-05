#!/usr/bin/env bash
watchdog_command() {
  case "$1" in
    check) watchdog_application_check ;;
    status)
      printf 'Docker Watchdog\nRoot: %s\nConfig: %s\n' "$WATCHDOG_ROOT" "$DOCKER_WATCHDOG_ENV"
      if [[ -f "$DOCKER_WATCHDOG_ENV" ]]; then printf 'Config status: present\n'; else printf 'Config status: missing\n'; fi ;;
    version) cat "$WATCHDOG_ROOT/VERSION" ;;
    help|-h|--help)
      cat <<'HELP'
Docker Watchdog
Usage: docker-watchdog <command>
Commands:
  check     Run container monitoring
  status    Show runtime and configuration status
  version   Show version
  help      Show this help
The default .env file is stored in the watchdog project directory.
HELP
      ;;
  esac
}
