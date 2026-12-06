#!/usr/bin/env bash
watchdog_load_config() {
  local config_file="$WATCHDOG_ROOT/.env"
  if [[ ! -f "$config_file" ]]; then
    printf 'ERROR: Configuration file not found: %s\n' "$config_file" >&2
    printf 'Create it using: cp "%s/.env.example" "%s"\n' "$WATCHDOG_ROOT" "$config_file" >&2
    return 1
  fi
  [[ -r "$config_file" ]] || { printf 'ERROR: Configuration is not readable.\n' >&2; return 1; }
  set -a
  # shellcheck disable=SC1090
  source "$config_file"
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
  : "${SMTP_ENABLED:=false}"
  : "${SMTP_HOST:=}"
  : "${SMTP_PORT:=587}"
  : "${SMTP_SECURITY:=starttls}"
  : "${SMTP_USERNAME:=}"
  : "${SMTP_PASSWORD:=}"
  : "${SMTP_FROM:=}"
  : "${SMTP_TO:=}"
  : "${SMTP_TIMEOUT:=15}"
  : "${WATCHDOG_DAILY_REPORT_TIME:=20:00}"
  case "$WATCHDOG_STATE_DIR" in /*) ;; *) WATCHDOG_STATE_DIR="$WATCHDOG_DATA_DIR/$WATCHDOG_STATE_DIR" ;; esac
  case "$WATCHDOG_LOG_FILE" in /*) ;; *) WATCHDOG_LOG_FILE="$WATCHDOG_DATA_DIR/$WATCHDOG_LOG_FILE" ;; esac
  case "$WATCHDOG_MAINTENANCE_DIR" in /*) ;; *) WATCHDOG_MAINTENANCE_DIR="$WATCHDOG_DATA_DIR/$WATCHDOG_MAINTENANCE_DIR" ;; esac
  : "${WATCHDOG_LOCK_FILE:=$WATCHDOG_DATA_DIR/var/watchdog.lock}"
  case "$WATCHDOG_LOCK_FILE" in /*) ;; *) WATCHDOG_LOCK_FILE="$WATCHDOG_DATA_DIR/$WATCHDOG_LOCK_FILE" ;; esac
  export WATCHDOG_DATA_DIR WATCHDOG_LABEL WATCHDOG_RESTART_LABEL WATCHDOG_STATE_DIR WATCHDOG_LOG_FILE WATCHDOG_LOCK_FILE WATCHDOG_TIMEZONE
  export WATCHDOG_MAINTENANCE_DIR WATCHDOG_MAINTENANCE_TIMEOUT
  export WATCHDOG_RESTART_MAX_ATTEMPTS WATCHDOG_RESTART_COOLDOWN
  export NTFY_ENABLED NTFY_SERVER NTFY_TOPIC NTFY_TOKEN NTFY_USERNAME NTFY_PASSWORD NTFY_PRIORITY NTFY_TAGS NTFY_TIMEOUT
  export SMTP_ENABLED SMTP_HOST SMTP_PORT SMTP_SECURITY SMTP_USERNAME SMTP_PASSWORD SMTP_FROM SMTP_TO SMTP_TIMEOUT WATCHDOG_DAILY_REPORT_TIME
  [[ "$NTFY_ENABLED" =~ ^(true|false)$ ]] || { printf 'ERROR: NTFY_ENABLED must be true or false.\n' >&2; return 1; }
  [[ "$SMTP_ENABLED" =~ ^(true|false)$ ]] || { printf 'ERROR: SMTP_ENABLED must be true or false.\n' >&2; return 1; }
  [[ "$NTFY_PRIORITY" =~ ^[1-5]$ ]] || { printf 'ERROR: NTFY_PRIORITY must be 1..5.\n' >&2; return 1; }
  [[ "$NTFY_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: NTFY_TIMEOUT must be a positive integer.\n' >&2; return 1; }
  [[ "$NTFY_SERVER" =~ ^https?://[^/[:space:]]+/?$ ]] || { printf 'ERROR: NTFY_SERVER must be an HTTP(S) origin without a path.\n' >&2; return 1; }
  [[ "$NTFY_TOPIC" =~ ^[A-Za-z0-9_-]+$ ]] || { printf 'ERROR: NTFY_TOPIC may contain only letters, numbers, underscores and hyphens.\n' >&2; return 1; }
  if [[ -n "$NTFY_TOKEN" && ( -n "$NTFY_USERNAME" || -n "$NTFY_PASSWORD" ) ]]; then printf 'ERROR: Configure either NTFY_TOKEN or Basic Auth, not both.\n' >&2; return 1; fi
  if [[ -n "$NTFY_USERNAME" && -z "$NTFY_PASSWORD" ]] || [[ -z "$NTFY_USERNAME" && -n "$NTFY_PASSWORD" ]]; then printf 'ERROR: NTFY_USERNAME and NTFY_PASSWORD must be configured together.\n' >&2; return 1; fi
  [[ "$SMTP_PORT" =~ ^[1-9][0-9]*$ ]] && (( SMTP_PORT <= 65535 )) || { printf 'ERROR: SMTP_PORT must be between 1 and 65535.\n' >&2; return 1; }
  [[ "$SMTP_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: SMTP_TIMEOUT must be a positive integer.\n' >&2; return 1; }
  case "$SMTP_SECURITY" in starttls|ssl|none) ;; *) printf 'ERROR: SMTP_SECURITY must be starttls, ssl or none.\n' >&2; return 1 ;; esac
  if [[ -n "$SMTP_USERNAME" && -z "$SMTP_PASSWORD" ]] || [[ -z "$SMTP_USERNAME" && -n "$SMTP_PASSWORD" ]]; then printf 'ERROR: SMTP_USERNAME and SMTP_PASSWORD must be configured together.\n' >&2; return 1; fi
  if [[ "$SMTP_ENABLED" == true ]]; then
    local smtp_recipient smtp_trimmed
    local -a smtp_recipients=()
    [[ "$SMTP_HOST" =~ ^[A-Za-z0-9.-]+$ ]] || { printf 'ERROR: SMTP_HOST must be a hostname or IPv4 address without a scheme or port.\n' >&2; return 1; }
    [[ "$SMTP_FROM" =~ ^[^[:space:]<>@,]+@[^[:space:]<>@,]+$ ]] || { printf 'ERROR: SMTP_FROM must be a valid email address.\n' >&2; return 1; }
    [[ -n "$SMTP_TO" && "$SMTP_TO" != *[
  [[ "$WATCHDOG_DAILY_REPORT_TIME" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { printf 'ERROR: WATCHDOG_DAILY_REPORT_TIME must use HH:MM (00:00..23:59).\n' >&2; return 1; }
  [[ "$WATCHDOG_MAINTENANCE_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_MAINTENANCE_TIMEOUT must be a positive integer.\n' >&2; return 1; }
  [[ "$WATCHDOG_RESTART_MAX_ATTEMPTS" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_RESTART_MAX_ATTEMPTS must be a positive integer.\n' >&2; return 1; }
  [[ "$WATCHDOG_RESTART_COOLDOWN" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_RESTART_COOLDOWN must be a positive integer.\n' >&2; return 1; }
}
\r'
  [[ "$WATCHDOG_DAILY_REPORT_TIME" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { printf 'ERROR: WATCHDOG_DAILY_REPORT_TIME must use HH:MM (00:00..23:59).\n' >&2; return 1; }
  [[ "$WATCHDOG_MAINTENANCE_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_MAINTENANCE_TIMEOUT must be a positive integer.\n' >&2; return 1; }
  [[ "$WATCHDOG_RESTART_MAX_ATTEMPTS" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_RESTART_MAX_ATTEMPTS must be a positive integer.\n' >&2; return 1; }
  [[ "$WATCHDOG_RESTART_COOLDOWN" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_RESTART_COOLDOWN must be a positive integer.\n' >&2; return 1; }
}
\n']* ]] || { printf 'ERROR: SMTP_TO must contain one or more email addresses without line breaks.\n' >&2; return 1; }
    IFS=',' read -r -a smtp_recipients <<< "$SMTP_TO"
    for smtp_recipient in "${smtp_recipients[@]}"; do
      smtp_trimmed="${smtp_recipient#"${smtp_recipient%%[![:space:]]*}"}"
      smtp_trimmed="${smtp_trimmed%"${smtp_trimmed##*[![:space:]]}"}"
      [[ "$smtp_trimmed" =~ ^[^[:space:]<>@,]+@[^[:space:]<>@,]+$ ]] || { printf 'ERROR: SMTP_TO contains an invalid email address.\n' >&2; return 1; }
    done
  fi
  [[ "$WATCHDOG_DAILY_REPORT_TIME" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { printf 'ERROR: WATCHDOG_DAILY_REPORT_TIME must use HH:MM (00:00..23:59).\n' >&2; return 1; }
  [[ "$WATCHDOG_MAINTENANCE_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_MAINTENANCE_TIMEOUT must be a positive integer.\n' >&2; return 1; }
  [[ "$WATCHDOG_RESTART_MAX_ATTEMPTS" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_RESTART_MAX_ATTEMPTS must be a positive integer.\n' >&2; return 1; }
  [[ "$WATCHDOG_RESTART_COOLDOWN" =~ ^[1-9][0-9]*$ ]] || { printf 'ERROR: WATCHDOG_RESTART_COOLDOWN must be a positive integer.\n' >&2; return 1; }
}
