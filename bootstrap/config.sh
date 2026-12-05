#!/usr/bin/env bash
watchdog_load_config() {
  if [[ ! -f "$DOCKER_WATCHDOG_ENV" ]]; then
    printf 'ERROR: Configuration file not found: %s\\n' "$DOCKER_WATCHDOG_ENV" >&2
    printf 'Create it using: cp "%s/.env.example" "%s"\\n' "$WATCHDOG_ROOT" "$DOCKER_WATCHDOG_ENV" >&2
    return 1
  fi
  [[ -r "$DOCKER_WATCHDOG_ENV" ]] || { printf 'ERROR: Configuration is not readable.\\n' >&2; return 1; }
  set -a
  # shellcheck disable=SC1090
  source "$DOCKER_WATCHDOG_ENV"
  set +a
}
watchdog_validate_config() {
  : "${WATCHDOG_DATA_DIR:=$WATCHDOG_ROOT}"
  : "${WATCHDOG_LABEL:=watchdog.enable}"
  : "${WATCHDOG_RESTART_LABEL:=watchdog.restart}"
  : "${WATCHDOG_STATE_DIR:=$WATCHDOG_DATA_DIR/var/states}"
  : "${WATCHDOG_LOG_FILE:=$WATCHDOG_DATA_DIR/var/watchdog.log}"
  : "${WATCHDOG_TIMEZONE:=Europe/Berlin}"
  : "${WATCHDOG_MAINTENANCE_DIR:=$WATCHDOG_DATA_DIR/var/maintenance}"
  : "${WATCHDOG_MAINTENANCE_TIMEOUT:=900}"
  : "${WATCHDOG_RESTART_MAX_ATTEMPTS:=3}"
  : "${WATCHDOG_RESTART_COOLDOWN:=300}"
  : "${NTFY_ENABLED:=false}"
  : "${NTFY_SERVER:=https://ntfy.sh}"
  : "${NTFY_TOPIC:=docker-monitoring}"
  : "${NTFY_TOKEN:=}"
  : "${NTFY_USERNAME:=}"
  : "${NTFY_PASSWORD:=}"
  : "${NTFY_PRIORITY:=4}"
  : "${NTFY_TAGS:=warning}"
  : "${NTFY_TIMEOUT:=10}"
  : "${WATCHDOG_DAILY_REPORT_TIME:=20:00}"
  case "$WATCHDOG_STATE_DIR" in /*) ;; *) WATCHDOG_STATE_DIR="$WATCHDOG_DATA_DIR/$WATCHDOG_STATE_DIR" ;; esac
  case "$WATCHDOG_LOG_FILE" in /*) ;; *) WATCHDOG_LOG_FILE="$WATCHDOG_DATA_DIR/$WATCHDOG_LOG_FILE" ;; esac
  case "$WATCHDOG_MAINTENANCE_DIR" in /*) ;; *) WATCHDOG_MAINTENANCE_DIR="$WATCHDOG_DATA_DIR/$WATCHDOG_MAINTENANCE_DIR" ;; esac
  : "${WATCHDOG_LOCK_FILE:=$WATCHDOG_DATA_DIR/var/watchdog.lock}"
  case "$WATCHDOG_LOCK_FILE" in /*) ;; *) WATCHDOG_LOCK_FILE="$WATCHDOG_DATA_DIR/$WATCHDOG_LOCK_FILE" ;; esac
  export WATCHDOG_DATA_DIR WATCHDOG_LABEL WATCHDOG_RESTART_LABEL WATCHDOG_STATE_DIR WATCHDOG_LOG_FILE WATCHDOG_LOCK_FILE WATCHDOG_TIMEZONE
  export WATCHDOG_MAINTENANCE_DIR WATCHDOG_MAINTENANCE_TIMEOUT
  export WATCHDOG_RESTART_MAX_ATTEMPTS WATCHDOG_RESTART_COOLDOWN
  export NTFY_ENABLED NTFY_SERVER NTFY_TOPIC NTFY_TOKEN NTFY_USERNAME NTFY_PASSWORD NTFY_PRIORITY NTFY_TAGS NTFY_TIMEOUT WATCHDOG_DAILY_REPORT_TIME
  [[ "$NTFY_ENABLED" =~ ^(true|false)$ ]] || { printf 'ERROR: NTFY_ENABLED must be true or false.\\n' >&2; return 1; }
  [[ "$NTFY_PRIORITY" =~ ^[1-5]$ ]] || { printf 'ERROR: NTFY_PRIORITY must be 1..5.\\n' >&2; return 1; }
  [[ "$NTFY_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: NTFY_TIMEOUT must be a positive integer.\\n' >&2; return 1; }
  [[ "$NTFY_SERVER" =~ ^https?://[^/[:space:]]+/?$ ]] || { printf 'ERROR: NTFY_SERVER must be an HTTP(S) origin without a path.\\n' >&2; return 1; }
  [[ "$NTFY_TOPIC" =~ ^[A-Za-z0-9_-]+$ ]] || { printf 'ERROR: NTFY_TOPIC may contain only letters, numbers, underscores and hyphens.\\n' >&2; return 1; }
  if [[ -n "$NTFY_TOKEN" && ( -n "$NTFY_USERNAME" || -n "$NTFY_PASSWORD" ) ]]; then printf 'ERROR: Configure either NTFY_TOKEN or Basic Auth, not both.\\n' >&2; return 1; fi
  if [[ -n "$NTFY_USERNAME" && -z "$NTFY_PASSWORD" ]] || [[ -z "$NTFY_USERNAME" && -n "$NTFY_PASSWORD" ]]; then printf 'ERROR: NTFY_USERNAME and NTFY_PASSWORD must be configured together.\\n' >&2; return 1; fi
  [[ "$WATCHDOG_DAILY_REPORT_TIME" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { printf 'ERROR: WATCHDOG_DAILY_REPORT_TIME must use HH:MM (00:00..23:59).\\n' >&2; return 1; }
  [[ "$WATCHDOG_MAINTENANCE_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_MAINTENANCE_TIMEOUT must be a positive integer.\\n' >&2; return 1; }
  [[ "$WATCHDOG_RESTART_MAX_ATTEMPTS" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_RESTART_MAX_ATTEMPTS must be a positive integer.\\n' >&2; return 1; }
  [[ "$WATCHDOG_RESTART_COOLDOWN" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_RESTART_COOLDOWN must be a positive integer.\\n' >&2; return 1; }
}
