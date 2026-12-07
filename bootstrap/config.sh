#!/usr/bin/env bash

watchdog_load_config() {
  local config_file="$WATCHDOG_ROOT/.env"
  local line key value quote rest line_number=0
  if [[ ! -e "$config_file" ]]; then
    watchdog_error "Configuration file not found: $config_file."
    printf 'Create it using: cp "%s/.env.example" "%s"\n' "$WATCHDOG_ROOT" "$config_file" >&2
    return 1
  fi
  if [[ -L "$config_file" || ! -f "$config_file" || ! -r "$config_file" ]]; then
    watchdog_error "Configuration must be a readable regular file and must not be a symlink: $config_file"
    return 1
  fi

  # Parse a deliberately small dotenv subset. Never source configuration as Bash:
  # values are data, not executable shell code. Variable expansion is unsupported.
  while IFS= read -r line || [[ -n "$line" ]]; do
    ((line_number += 1))
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    line="${line#export }"
    if [[ ! "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=(.*)$ ]]; then
      watchdog_error "Invalid .env syntax at line $line_number."
      return 1
    fi
    key="${BASH_REMATCH[1]}"
    value="${BASH_REMATCH[2]}"
    case "$key" in
      DOCKER_WATCHDOG_CONFIG_VERSION|WATCHDOG_BROKER_SOCKET|WATCHDOG_LABEL|WATCHDOG_RESTART_LABEL|WATCHDOG_STATE_DIR|WATCHDOG_LOCK_FILE|WATCHDOG_TIMEZONE|WATCHDOG_RESTART_MAX_ATTEMPTS|WATCHDOG_RESTART_COOLDOWN|WATCHDOG_LOG_ENABLED|WATCHDOG_LOG_FILE|WATCHDOG_LOG_LEVEL|WATCHDOG_LOG_MAX_SIZE_MB|WATCHDOG_LOG_ROTATIONS|MONITORING_LOG_ENABLED|MONITORING_LOG_FILE|MONITORING_LOG_MAX_SIZE_MB|MONITORING_LOG_ROTATIONS|WATCHDOG_MAINTENANCE_DIR|WATCHDOG_MAINTENANCE_TIMEOUT|NTFY_ENABLED|NTFY_SERVER|NTFY_TOPIC|NTFY_TOKEN|NTFY_USERNAME|NTFY_PASSWORD|NTFY_PRIORITY|NTFY_TAGS|NTFY_TIMEOUT|SMTP_ENABLED|SMTP_HOST|SMTP_PORT|SMTP_SECURITY|SMTP_USERNAME|SMTP_PASSWORD|SMTP_FROM|SMTP_TO|SMTP_TIMEOUT|WATCHDOG_DAILY_REPORT_TIME) ;;
      *) continue ;; # Preserve forward-compatible or legacy keys as inert data.
    esac
    value="${value#"${value%%[![:space:]]*}"}"
    if [[ "$value" == \"* || "$value" == \'* ]]; then
      quote="${value:0:1}"
      rest="${value:1}"
      if [[ "$rest" != *"$quote" ]]; then
        watchdog_error "Unterminated quoted value for '$key' at line $line_number."
        return 1
      fi
      value="${rest%%"$quote"*}"
      rest="${rest#*"$quote"}"
      [[ -z "${rest//[[:space:]]/}" || "$rest" == \#* || "$rest" == [[:space:]]\#* ]] || {
        watchdog_error "Unexpected characters after quoted value for '$key' at line $line_number."
        return 1
      }
    else
      if [[ "$value" =~ [[:space:]]# ]]; then value="${value%%[[:space:]]#*}"; fi
      value="${value%"${value##*[![:space:]]}"}"
    fi
    printf -v "$key" '%s' "$value"
    # shellcheck disable=SC2163 # Dynamic export of the validated configuration key.
    export "$key"
  done < "$config_file"
}
watchdog_validate_config() {
  : "${WATCHDOG_DATA_DIR:=$WATCHDOG_ROOT}"
  : "${WATCHDOG_BROKER_SOCKET:=/run/docker-watchdog/broker.sock}"
  : "${WATCHDOG_LABEL:=watchdog.enable}"
  : "${WATCHDOG_RESTART_LABEL:=watchdog.restart}"
  : "${WATCHDOG_STATE_DIR:=$WATCHDOG_DATA_DIR/var/states}"
  : "${WATCHDOG_LOG_ENABLED:=true}"
  : "${WATCHDOG_LOG_FILE:=./log/watchdog.log}"
  : "${WATCHDOG_LOG_LEVEL:=INFO}"
  : "${WATCHDOG_LOG_MAX_SIZE_MB:=10}"
  : "${WATCHDOG_LOG_ROTATIONS:=5}"
  : "${MONITORING_LOG_ENABLED:=true}"
  : "${MONITORING_LOG_FILE:=./log/monitoring.log}"
  : "${MONITORING_LOG_MAX_SIZE_MB:=10}"
  : "${MONITORING_LOG_ROTATIONS:=5}"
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
  case "$WATCHDOG_LOG_FILE" in
    ./var/watchdog.log|var/watchdog.log|/var/log/docker-watchdog/watchdog.log) WATCHDOG_LOG_FILE="$WATCHDOG_DATA_DIR/log/watchdog.log" ;;
    /*) ;;
    *) WATCHDOG_LOG_FILE="$WATCHDOG_DATA_DIR/$WATCHDOG_LOG_FILE" ;;
  esac
  case "$MONITORING_LOG_FILE" in
    ./var/monitoring.log|var/monitoring.log|/var/log/docker-watchdog/monitoring.log) MONITORING_LOG_FILE="$WATCHDOG_DATA_DIR/log/monitoring.log" ;;
    /*) ;;
    *) MONITORING_LOG_FILE="$WATCHDOG_DATA_DIR/$MONITORING_LOG_FILE" ;;
  esac
  case "$WATCHDOG_MAINTENANCE_DIR" in /*) ;; *) WATCHDOG_MAINTENANCE_DIR="$WATCHDOG_DATA_DIR/$WATCHDOG_MAINTENANCE_DIR" ;; esac
  : "${WATCHDOG_LOCK_FILE:=$WATCHDOG_DATA_DIR/var/watchdog.lock}"
  case "$WATCHDOG_LOCK_FILE" in /*) ;; *) WATCHDOG_LOCK_FILE="$WATCHDOG_DATA_DIR/$WATCHDOG_LOCK_FILE" ;; esac
  export WATCHDOG_DATA_DIR WATCHDOG_BROKER_SOCKET WATCHDOG_LABEL WATCHDOG_RESTART_LABEL WATCHDOG_STATE_DIR WATCHDOG_LOG_ENABLED WATCHDOG_LOG_FILE WATCHDOG_LOG_LEVEL WATCHDOG_LOG_MAX_SIZE_MB WATCHDOG_LOG_ROTATIONS MONITORING_LOG_ENABLED MONITORING_LOG_FILE MONITORING_LOG_MAX_SIZE_MB MONITORING_LOG_ROTATIONS WATCHDOG_LOCK_FILE WATCHDOG_TIMEZONE
  export WATCHDOG_MAINTENANCE_DIR WATCHDOG_MAINTENANCE_TIMEOUT WATCHDOG_RESTART_MAX_ATTEMPTS WATCHDOG_RESTART_COOLDOWN
  export NTFY_ENABLED NTFY_SERVER NTFY_TOPIC NTFY_TOKEN NTFY_USERNAME NTFY_PASSWORD NTFY_PRIORITY NTFY_TAGS NTFY_TIMEOUT
  export SMTP_ENABLED SMTP_HOST SMTP_PORT SMTP_SECURITY SMTP_USERNAME SMTP_PASSWORD SMTP_FROM SMTP_TO SMTP_TIMEOUT WATCHDOG_DAILY_REPORT_TIME
  [[ "$WATCHDOG_BROKER_SOCKET" =~ ^/run/docker-watchdog/[A-Za-z0-9_.-]+\\.sock$ ]] || { watchdog_error "WATCHDOG_BROKER_SOCKET must be a socket path directly inside /run/docker-watchdog."; return 1; }\n  [[ "$WATCHDOG_LOG_ENABLED" =~ ^(true|false)$ ]] || { watchdog_error "WATCHDOG_LOG_ENABLED must be true or false."; return 1; }
  [[ "$MONITORING_LOG_ENABLED" =~ ^(true|false)$ ]] || { watchdog_error "MONITORING_LOG_ENABLED must be true or false."; return 1; }
  [[ "$WATCHDOG_LOG_LEVEL" =~ ^(DEBUG|INFO|WARN|ERROR)$ ]] || { watchdog_error "WATCHDOG_LOG_LEVEL must be DEBUG, INFO, WARN or ERROR."; return 1; }
  [[ "$WATCHDOG_LOG_MAX_SIZE_MB" =~ ^[1-9][0-9]*$ ]] && (( WATCHDOG_LOG_MAX_SIZE_MB <= 1024 )) || { watchdog_error "WATCHDOG_LOG_MAX_SIZE_MB must be between 1 and 1024."; return 1; }
  [[ "$WATCHDOG_LOG_ROTATIONS" =~ ^[1-9][0-9]*$ ]] && (( WATCHDOG_LOG_ROTATIONS <= 20 )) || { watchdog_error "WATCHDOG_LOG_ROTATIONS must be between 1 and 20."; return 1; }
  [[ "$MONITORING_LOG_MAX_SIZE_MB" =~ ^[1-9][0-9]*$ ]] && (( MONITORING_LOG_MAX_SIZE_MB <= 1024 )) || { watchdog_error "MONITORING_LOG_MAX_SIZE_MB must be between 1 and 1024."; return 1; }
  [[ "$MONITORING_LOG_ROTATIONS" =~ ^[1-9][0-9]*$ ]] && (( MONITORING_LOG_ROTATIONS <= 20 )) || { watchdog_error "MONITORING_LOG_ROTATIONS must be between 1 and 20."; return 1; }
  [[ "$NTFY_ENABLED" =~ ^(true|false)$ ]] || { watchdog_error "NTFY_ENABLED must be true or false."; return 1; }
  [[ "$SMTP_ENABLED" =~ ^(true|false)$ ]] || { watchdog_error "SMTP_ENABLED must be true or false."; return 1; }
  [[ "$NTFY_PRIORITY" =~ ^[1-5]$ ]] || { watchdog_error "NTFY_PRIORITY must be 1..5."; return 1; }
  [[ "$NTFY_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { watchdog_error "NTFY_TIMEOUT must be a positive integer."; return 1; }
  [[ "$NTFY_SERVER" =~ ^https?://[^/[:space:]]+/?$ ]] || { watchdog_error "NTFY_SERVER must be an HTTP(S) origin without a path."; return 1; }
  [[ "$NTFY_TOPIC" =~ ^[A-Za-z0-9_-]+$ ]] || { watchdog_error "NTFY_TOPIC may contain only letters, numbers, underscores and hyphens."; return 1; }
  if [[ -n "$NTFY_TOKEN" && ( -n "$NTFY_USERNAME" || -n "$NTFY_PASSWORD" ) ]]; then watchdog_error "Configure either NTFY_TOKEN or Basic Auth, not both."; return 1; fi
  if [[ -n "$NTFY_USERNAME" && -z "$NTFY_PASSWORD" ]] || [[ -z "$NTFY_USERNAME" && -n "$NTFY_PASSWORD" ]]; then watchdog_error "NTFY_USERNAME and NTFY_PASSWORD must be configured together."; return 1; fi
  [[ "$SMTP_PORT" =~ ^[1-9][0-9]*$ ]] && (( SMTP_PORT <= 65535 )) || { watchdog_error "SMTP_PORT must be between 1 and 65535."; return 1; }
  [[ "$SMTP_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { watchdog_error "SMTP_TIMEOUT must be a positive integer."; return 1; }
  case "$SMTP_SECURITY" in starttls|ssl|none) ;; *) watchdog_error "SMTP_SECURITY must be starttls, ssl or none."; return 1 ;; esac
  if [[ -n "$SMTP_USERNAME" && -z "$SMTP_PASSWORD" ]] || [[ -z "$SMTP_USERNAME" && -n "$SMTP_PASSWORD" ]]; then watchdog_error "SMTP_USERNAME and SMTP_PASSWORD must be configured together."; return 1; fi
  if [[ "$SMTP_ENABLED" == true ]]; then
    local smtp_recipient smtp_trimmed; local -a smtp_recipients=()
    [[ "$SMTP_HOST" =~ ^[A-Za-z0-9.-]+$ ]] || { watchdog_error "SMTP_HOST must be a hostname or IPv4 address without a scheme or port."; return 1; }
    [[ "$SMTP_FROM" =~ ^[^[:space:]@,]+@[^[:space:]@,]+$ ]] || { watchdog_error "SMTP_FROM must be a valid email address."; return 1; }
    [[ -n "$SMTP_TO" && "$SMTP_TO" != *$'\r'* && "$SMTP_TO" != *$'\n'* ]] || { watchdog_error "SMTP_TO must contain one or more email addresses without line breaks."; return 1; }
    IFS=',' read -r -a smtp_recipients <<< "$SMTP_TO"
    for smtp_recipient in "${smtp_recipients[@]}"; do
      smtp_trimmed="${smtp_recipient#"${smtp_recipient%%[![:space:]]*}"}"
      smtp_trimmed="${smtp_trimmed%"${smtp_trimmed##*[![:space:]]}"}"
      [[ "$smtp_trimmed" =~ ^[^[:space:]@,]+@[^[:space:]@,]+$ ]] || { watchdog_error "SMTP_TO contains an invalid email address."; return 1; }
    done
  fi
  [[ "$WATCHDOG_DAILY_REPORT_TIME" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { watchdog_error "WATCHDOG_DAILY_REPORT_TIME must use HH:MM (00:00..23:59)."; return 1; }
  [[ "$WATCHDOG_MAINTENANCE_TIMEOUT" =~ ^[1-9][0-9]*$ ]] || { watchdog_error "WATCHDOG_MAINTENANCE_TIMEOUT must be a positive integer."; return 1; }
  [[ "$WATCHDOG_RESTART_MAX_ATTEMPTS" =~ ^[1-9][0-9]*$ ]] || { watchdog_error "WATCHDOG_RESTART_MAX_ATTEMPTS must be a positive integer."; return 1; }
  [[ "$WATCHDOG_RESTART_COOLDOWN" =~ ^[1-9][0-9]*$ ]] || { watchdog_error "WATCHDOG_RESTART_COOLDOWN must be a positive integer."; return 1; }
}
