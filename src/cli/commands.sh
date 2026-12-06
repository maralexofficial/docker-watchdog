#!/usr/bin/env bash

watchdog_notify_test() {
  if [[ "${NTFY_ENABLED:-false}" != "true" ]]; then
    printf 'ERROR: ntfy notifications are disabled. Set NTFY_ENABLED=true in %s/.env first.\n' "$WATCHDOG_ROOT" >&2
    return 1
  fi

  local hostname timestamp message
  hostname="$(hostname 2>/dev/null || printf 'unknown')"
  timestamp="$(TZ="$WATCHDOG_TIMEZONE" date '+%Y-%m-%d %H:%M:%S %Z')" || return 1
  printf -v message 'ntfy delivery is working.\nHost: %s\nTime: %s' "$hostname" "$timestamp"

  if watchdog_notify "[Docker Watchdog] Test notification" "$message" "$NTFY_PRIORITY" "$NTFY_TAGS"; then
    printf 'SUCCESS: Test notification sent to %s (topic: %s).\n' "$NTFY_SERVER" "$NTFY_TOPIC"
  else
    printf 'ERROR: Could not send the ntfy test notification. Check the server, topic, credentials and network connectivity.\n' >&2
    return 1
  fi
}

watchdog_command() {
  case "$1" in
    check) watchdog_application_check ;;
    notify-test|ntfy-test) watchdog_notify_test ;;
    status)
      printf 'Docker Watchdog\nRoot: %s\nConfig: %s\n' "$WATCHDOG_ROOT" "$WATCHDOG_ROOT/.env"
      if [[ -f "$WATCHDOG_ROOT/.env" ]]; then printf 'Config status: present\n'; else printf 'Config status: missing\n'; fi ;;
    version) cat "$WATCHDOG_ROOT/VERSION" ;;
    help|-h|--help)
      cat <<'HELP'
Docker Watchdog
Usage: docker-watchdog <command>
Commands:
  check        Run container monitoring
  notify-test  Send a test notification using the configured ntfy settings
  ntfy-test    Alias for notify-test
  status       Show runtime and configuration status
  version      Show version
  help         Show this help
The default .env file is stored in the watchdog project directory.
HELP
      ;;
  esac
}
