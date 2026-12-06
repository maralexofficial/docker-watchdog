#!/usr/bin/env bash
watchdog_cli_error() {
  if declare -F watchdog_error >/dev/null 2>&1; then watchdog_error "$@"
  else printf '[ERROR] %s\n' "$*" >&2; fi
}
watchdog_notify_test_channel() {
  local channel="$1" hostname timestamp message title
  hostname="$(hostname 2>/dev/null || printf 'unknown')"
  timestamp="$(TZ="$WATCHDOG_TIMEZONE" date '+%Y-%m-%d %H:%M:%S %Z')" || return 1
  watchdog_message_template notification_test "" "$hostname" "Time: $timestamp" || return 1
  title="$EVENT_TITLE"; message="$EVENT_MESSAGE"
  case "$channel" in
    log)
      if [[ "${MONITORING_LOG_ENABLED:-true}" != true ]]; then watchdog_cli_error "Monitoring log is disabled. Set MONITORING_LOG_ENABLED=true in $WATCHDOG_ROOT/.env."; return 1; fi
      if watchdog_monitoring_log INFO "$message"; then
        printf 'SUCCESS: monitoring log test written to %s.\\n' "$MONITORING_LOG_FILE"
      else watchdog_cli_error "Monitoring log test failed. Check the log path and filesystem permissions."; return 1; fi ;;
    ntfy)
      if [[ "${NTFY_ENABLED:-false}" != true ]]; then watchdog_cli_error "ntfy is disabled. Set NTFY_ENABLED=true in $WATCHDOG_ROOT/.env."; return 1; fi
      if watchdog_ntfy_notify "$title" "$message" "$NTFY_PRIORITY" "$NTFY_TAGS"; then
        printf 'SUCCESS: ntfy test notification sent to %s (topic: %s).\n' "$NTFY_SERVER" "$NTFY_TOPIC"
      else watchdog_cli_error "ntfy test notification failed. Check server, topic, credentials and connectivity."; return 1; fi ;;
    smtp)
      if [[ "${SMTP_ENABLED:-false}" != true ]]; then watchdog_cli_error "SMTP is disabled. Set SMTP_ENABLED=true in $WATCHDOG_ROOT/.env."; return 1; fi
      if watchdog_smtp_notify "$title" "$message"; then
        printf 'SUCCESS: SMTP test email sent via %s:%s to %s.\n' "$SMTP_HOST" "$SMTP_PORT" "$SMTP_TO"
      else watchdog_cli_error "SMTP test email failed. Check host, port, TLS mode, credentials and recipient."; return 1; fi ;;
  esac
}
watchdog_notify_test() {
  local requested="${1:-}" failed=0 tested=0 channel
  if (($# > 1)); then watchdog_cli_error "Usage: docker-watchdog notify-test [log|ntfy|smtp|all]"; return 2; fi
  case "$requested" in
    ""|all)
      if [[ "${MONITORING_LOG_ENABLED:-true}" != true && "${NTFY_ENABLED:-false}" != true && "${SMTP_ENABLED:-false}" != true ]]; then
        watchdog_cli_error "No event output is enabled. Enable MONITORING_LOG_ENABLED, NTFY_ENABLED or SMTP_ENABLED in $WATCHDOG_ROOT/.env."; return 1
      fi
      for channel in log ntfy smtp; do
        if [[ "$channel" == log && "${MONITORING_LOG_ENABLED:-true}" == true ]] || [[ "$channel" == ntfy && "${NTFY_ENABLED:-false}" == true ]] || [[ "$channel" == smtp && "${SMTP_ENABLED:-false}" == true ]]; then
          ((tested += 1)); watchdog_notify_test_channel "$channel" || failed=1
        fi
      done ;;
    log|ntfy|smtp) ((tested += 1)); watchdog_notify_test_channel "$requested" || failed=1 ;;
    *) watchdog_cli_error "Unknown notification channel: $requested. Usage: docker-watchdog notify-test [log|ntfy|smtp|all]"; return 2 ;;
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
      if [[ -f "$WATCHDOG_ROOT/.env" ]]; then printf 'Config status: present\n'; else printf 'Config status: missing\n'; fi
      printf 'Application log: %s (%s, level %s)\n' "$WATCHDOG_LOG_FILE" "$WATCHDOG_LOG_ENABLED" "$WATCHDOG_LOG_LEVEL"
      printf 'Monitoring log: %s (%s)\n' "$MONITORING_LOG_FILE" "$MONITORING_LOG_ENABLED"
      printf 'ntfy: %s | SMTP: %s\n' "$NTFY_ENABLED" "$SMTP_ENABLED" ;;
    version) cat "$WATCHDOG_ROOT/VERSION" ;;
    help|-h|--help)
      cat <<'HELP'
Docker Watchdog
Usage: docker-watchdog <command> [arguments]
Commands:
  check        Run container monitoring
  notify-test  Test all enabled outputs or one: log, ntfy, smtp, all
  status       Show runtime and configuration status
  version      Show version
  help         Show this help
The default .env file is stored in the watchdog project directory.
HELP
      ;;
  esac
}
