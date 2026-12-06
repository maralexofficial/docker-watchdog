#!/usr/bin/env bash
# Central event catalog. Every external monitoring output receives the same
# rendered title and body; transports must not rewrite event content.
watchdog_message_template() {
  local event="$1" container="${2:-}" host="${3:-$(hostname 2>/dev/null || printf unknown)}" details="${4:-}"
  EVENT_LEVEL="INFO"; EVENT_TITLE=""; EVENT_MESSAGE=""
  case "$event" in
    container_down)
      EVENT_LEVEL="WARNING"; EVENT_TITLE="Docker Alert: $container"
      EVENT_MESSAGE="Docker container \"$container\" is DOWN on host \"$host\"." ;;
    container_recovered)
      EVENT_LEVEL="SUCCESS"; EVENT_TITLE="Docker Recovery: $container"
      EVENT_MESSAGE="Docker container \"$container\" has recovered and is running on host \"$host\"." ;;
    restart_attempt)
      EVENT_LEVEL="WARNING"; EVENT_TITLE="Docker Recovery Attempt: $container"
      EVENT_MESSAGE="Docker Watchdog is attempting to restart container \"$container\" on host \"$host\". $details" ;;
    restart_failed)
      EVENT_LEVEL="ERROR"; EVENT_TITLE="Docker Recovery Failed: $container"
      EVENT_MESSAGE="Docker Watchdog could not restart container \"$container\" on host \"$host\". $details" ;;
    recovery_exhausted)
      EVENT_LEVEL="ERROR"; EVENT_TITLE="Docker Recovery Paused: $container"
      EVENT_MESSAGE="Automatic recovery for Docker container \"$container\" is paused on host \"$host\" because the maximum number of restart attempts was reached. $details" ;;
    daily_report)
      EVENT_LEVEL="INFO"; EVENT_TITLE="[Docker Watchdog] Daily Docker report"; EVENT_MESSAGE="$details" ;;
    notification_test)
      EVENT_LEVEL="INFO"; EVENT_TITLE="[Docker Watchdog] Test notification"
      EVENT_MESSAGE="Docker Watchdog test notification on host \"$host\". Container: not applicable (manual test). $details" ;;
    *) watchdog_log_error "Unknown monitoring message template: $event"; return 2 ;;
  esac
}
watchdog_emit_event() {
  local event="$1" container="${2:-}" details="${3:-}" priority="${4:-${NTFY_PRIORITY:-4}}" tags="${5:-${NTFY_TAGS:-warning}}"
  watchdog_message_template "$event" "$container" "$(hostname 2>/dev/null || printf unknown)" "$details" || return $?
  watchdog_notify "$EVENT_TITLE" "$EVENT_MESSAGE" "$priority" "$tags" "$EVENT_LEVEL"
}
