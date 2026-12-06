#!/usr/bin/env bash

watchdog_cli_error() {
  if declare -F watchdog_error >/dev/null 2>&1; then
    watchdog_error "$@"
  else
    printf '[ERROR] %s\\n' "$*" >&2
  fi
}

watchdog_notify_test_channel() {
  local channel="$1" hostname timestamp message
  hostname="$(hostname 2>/dev/null || printf 'unknown')"
  timestamp="$(TZ="$WATCHDOG_TIMEZONE" date '+%Y-%m-%d %H:%M:%S %Z')" || return 1
  printf -v message 'Docker Watchdog test notification.\nHost: %s\nTime: %s' "$hostname" "$timestamp"

  case "$channel" in
    ntfy)
      if [[ "${NTFY_ENABLED:-false}" != true ]]; then
        watchdog_cli_error "ntfy is disabled. Set NTFY_ENABLED=true in $WATCHDOG_ROOT/.env."
        return 1
      fi
      if watchdog_ntfy_notify "[Docker Watchdog] Test notification" "$message" "$NTFY_PRIORITY" "$NTFY_TAGS"; then
        printf 'SUCCESS: ntfy test notification sent to %s (topic: %s).\n' "$NTFY_SERVER" "$NTFY_TOPIC"
      else
        watchdog_cli_error "ntfy test notification failed. Check server, topic, credentials and connectivity."
        return 1
      fi
      ;;
    smtp)
      if [[ "${SMTP_ENABLED:-false}" != true ]]; then
        watchdog_cli_error "SMTP is disabled. Set SMTP_ENABLED=true in $WATCHDOG_ROOT/.env."
        return 1
      fi
      if watchdog_smtp_notify "[Docker Watchdog] Test notification" "$message"; then
        printf 'SUCCESS: SMTP test email sent via %s:%s to %s.\n' "$SMTP_HOST" "$SMTP_PORT" "$SMTP_TO"
      else
        watchdog_cli_error "SMTP test email failed. Check host, port, TLS mode, credentials and recipient."
        return 1
      fi
      ;;
  esac
}

watchdog_notify_test() {
  local requested="${1:-}" failed=0 tested=0 channel
  if (($# > 1)); then
    watchdog_cli_error "Usage: docker-watchdog notify-test [ntfy|smtp|all]"
    return 2
  fi
  case "$requested" in
    ""|all)
      if [[ "${NTFY_ENABLED:-false}" != true && "${SMTP_ENABLED:-false}" != true ]]; then
        watchdog_cli_error "No notification channel is enabled. Enable NTFY_ENABLED or SMTP_ENABLED in $WATCHDOG_ROOT/.env."
        return 1
      fi
      for channel in ntfy smtp; do
        if [[ "$channel" == ntfy && "${NTFY_ENABLED:-false}" == true ]] || [[ "$channel" == smtp && "${SMTP_ENABLED:-false}" == true ]]; then
          ((tested += 1))
          watchdog_notify_test_channel "$channel" || failed=1
        fi
      done
      ;;
    ntfy|smtp)
      ((tested += 1))
      watchdog_notify_test_channel "$requested" || failed=1
      ;;
    *)
      watchdog_cli_error "Unknown notification channel: $requested. Usage: docker-watchdog notify-test [ntfy|smtp|all]"
      return 2
      ;;
  esac
  (( tested > 0 )) || return 1
  return "$failed"
}

watchdog_command() {
  case "$1" in
    check) watchdog_application_check ;;
    notify-test) shift; watchdog_notify_test "$@" ;;
    status)
      printf 'Docker Watchdog\nRoot: %s\nConfig: %s\n' "$WATCHDOG_ROOT" "$WATCHDOG_ROOT/.env"
      if [[ -f "$WATCHDOG_ROOT/.env" ]]; then printf 'Config status: present\n'; else printf 'Config status: missing\n'; fi ;;
    version) cat "$WATCHDOG_ROOT/VERSION" ;;
    help|-h|--help)
      cat <<'HELP'
Docker Watchdog
Usage: docker-watchdog <command> [arguments]
Commands:
  check        Run container monitoring
  notify-test  Test all enabled channels or one: ntfy, smtp, all
  status       Show runtime and configuration status
  version      Show version
  help         Show this help
The default .env file is stored in the watchdog project directory.
HELP
      ;;
  esac
}
