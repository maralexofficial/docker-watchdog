#!/usr/bin/env bash
watchdog_log_level_value() {
  case "${1:-INFO}" in DEBUG) printf '0' ;; INFO) printf '1' ;; WARN|WARNING) printf '2' ;; ERROR) printf '3' ;; *) return 1 ;; esac
}
watchdog_log_prepare_directory() {
  local log_dir="$1"
  if [[ ! -d "$log_dir" ]]; then
    (umask 027; mkdir -p -- "$log_dir") || { printf '[WARN] Cannot prepare log directory: %s\n' "$log_dir" >&2; return 1; }
  fi
  if [[ -L "$log_dir" || ! -d "$log_dir" ]]; then printf '[WARN] Log directory is not a real directory: %s\n' "$log_dir" >&2; return 1; fi
}
watchdog_log_rotate_file() {
  local file="$1" max_mb="$2" rotations="$3" incoming="$4"
  local max_bytes size incoming_bytes index target source
  [[ "$max_mb" =~ ^[1-9][0-9]*$ && "$rotations" =~ ^[1-9][0-9]*$ ]] || { printf '[WARN] Invalid log rotation settings for %s.\n' "$file" >&2; return 1; }
  max_bytes=$((max_mb * 1024 * 1024))
  if [[ -L "$file" || ( -e "$file" && ! -f "$file" ) ]]; then printf '[WARN] Log path is not a regular file: %s\n' "$file" >&2; return 1; fi
  [[ -f "$file" ]] || return 0
  size="$(stat -c '%s' -- "$file" 2>/dev/null)" || { printf '[WARN] Cannot inspect log size: %s\n' "$file" >&2; return 1; }
  incoming_bytes="$(printf '%s\n' "$incoming" | wc -c)"
  (( size + incoming_bytes > max_bytes )) || return 0
  for ((index = 1; index <= rotations; index++)); do
    target="$file.$index"
    if [[ -e "$target" || -L "$target" ]]; then
      [[ -f "$target" && ! -L "$target" ]] || { printf '[WARN] Refusing unsafe rotated log path: %s\n' "$target" >&2; return 1; }
    fi
  done
  for ((index = rotations; index >= 1; index--)); do
    target="$file.$index"
    if (( index == rotations )); then rm -f -- "$target" || return 1
    else
      source="$file.$index"
      if [[ -f "$source" ]]; then mv -f -- "$source" "$file.$((index + 1))" || return 1; fi
    fi
  done
  mv -- "$file" "$file.1" || { printf '[WARN] Cannot rotate log file: %s\n' "$file" >&2; return 1; }
  chmod 0640 -- "$file.1" || return 1
  (umask 027; : > "$file") || { printf '[WARN] Cannot create new log file after rotation: %s\n' "$file" >&2; return 1; }
  chmod 0640 -- "$file"
}
watchdog_log_append() {
  local file="$1" max_mb="$2" rotations="$3" line="$4" log_dir
  log_dir="$(dirname -- "$file")" || return 1
  watchdog_log_prepare_directory "$log_dir" || return 1
  watchdog_log_rotate_file "$file" "$max_mb" "$rotations" "$line" || return 1
  if [[ -L "$file" || ( -e "$file" && ! -f "$file" ) ]]; then printf '[WARN] Log path is not a regular file: %s\n' "$file" >&2; return 1; fi
  (umask 027; printf '%s\n' "$line" >> "$file") || { printf '[WARN] Cannot write to log file (disk may be full): %s\n' "$file" >&2; return 1; }
  chmod 0640 -- "$file" || { printf '[WARN] Cannot set log file permissions: %s\n' "$file" >&2; return 1; }
}
watchdog_log() {
  [[ "${WATCHDOG_LOG_ENABLED:-true}" == true ]] || return 0
  local level="INFO"
  if [[ "${1:-}" =~ ^(DEBUG|INFO|WARN|ERROR)$ ]]; then level="$1"; shift; fi
  local configured_value message_value message timestamp
  configured_value="$(watchdog_log_level_value "${WATCHDOG_LOG_LEVEL:-INFO}")" || { printf '[ERROR] Invalid WATCHDOG_LOG_LEVEL.\n' >&2; return 1; }
  message_value="$(watchdog_log_level_value "$level")" || return 1
  (( message_value >= configured_value )) || return 0
  timestamp="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date '+%Y-%m-%d %H:%M:%S')" || return 1
  message="[$timestamp] [$level] $*"
  case "$level" in ERROR|WARN) printf '%s\n' "$message" >&2 ;; *) printf '%s\n' "$message" ;; esac
  [[ -n "${WATCHDOG_LOG_FILE:-}" ]] || return 0
  watchdog_log_append "$WATCHDOG_LOG_FILE" "${WATCHDOG_LOG_MAX_SIZE_MB:-10}" "${WATCHDOG_LOG_ROTATIONS:-5}" "$message"
}
watchdog_log_debug() { watchdog_log DEBUG "$@"; }
watchdog_log_info() { watchdog_log INFO "$@"; }
watchdog_log_warn() { watchdog_log WARN "$@"; }
watchdog_log_error() { watchdog_log ERROR "$@"; }
watchdog_monitoring_log() {
  local level="$1" message="$2" timestamp line
  [[ "${MONITORING_LOG_ENABLED:-true}" == true && -n "${MONITORING_LOG_FILE:-}" ]] || return 0
  timestamp="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date '+%Y-%m-%d %H:%M:%S')" || return 1
  line="[$timestamp] [$level] $message"
  watchdog_log_append "$MONITORING_LOG_FILE" "${MONITORING_LOG_MAX_SIZE_MB:-10}" "${MONITORING_LOG_ROTATIONS:-5}" "$line"
}
