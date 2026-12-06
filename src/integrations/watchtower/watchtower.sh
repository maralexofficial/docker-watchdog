#!/usr/bin/env bash

watchdog_watchtower_marker_path() {
  local container_name="$1"
  # Docker container names are restricted to this character set. Keep the
  # original name so distinct valid names can never collapse to one marker.
  [[ "$container_name" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || return 1
  printf '%s/%s.pre-update\n' "$WATCHDOG_MAINTENANCE_DIR" "$container_name"
}

watchdog_watchtower_maintenance_active() {
  local container_name="$1" marker modified_at now age marker_content
  marker="$(watchdog_watchtower_marker_path "$container_name")" || {
    watchdog_log_error "Invalid Docker container name while checking Watchtower maintenance; suppressing recovery."
    return 0
  }

  if [[ -L "$WATCHDOG_MAINTENANCE_DIR" || ( -e "$WATCHDOG_MAINTENANCE_DIR" && ! -d "$WATCHDOG_MAINTENANCE_DIR" ) ]]; then
    watchdog_log_error "Watchtower maintenance directory is not a real directory; suppressing recovery for $container_name."
    return 0
  fi
  if [[ ! -e "$marker" && ! -L "$marker" ]]; then return 1; fi
  if [[ -L "$marker" || ! -f "$marker" ]]; then
    watchdog_log_error "Watchtower maintenance marker for $container_name is not a regular file; suppressing recovery."
    return 0
  fi

  marker_content="$(<"$marker")"
  if [[ "$marker_content" != "docker-watchdog-watchtower:v1:$container_name" ]]; then
    watchdog_log_warn "Watchtower maintenance marker for $container_name has invalid content; suppressing recovery until it expires."
  fi

  if ! modified_at="$(stat -c '%Y' -- "$marker" 2>/dev/null)" ||
    ! now="$(date +%s)"; then
    watchdog_log_error "Cannot validate Watchtower maintenance marker for $container_name; suppressing recovery as a safety measure."
    return 0
  fi

  if (( modified_at > now )); then
    watchdog_log_warn "Watchtower maintenance marker for $container_name has a future timestamp; suppressing recovery."
    return 0
  fi

  age=$((now - modified_at))
  if (( age > WATCHDOG_MAINTENANCE_TIMEOUT )); then
    if ! rm -f -- "$marker"; then
      watchdog_log_error "Stale Watchtower maintenance marker for $container_name cannot be removed; suppressing recovery."
      return 0
    fi
    watchdog_log_warn "Expired Watchtower maintenance marker for $container_name was cleared after ${age}s."
    return 1
  fi

  return 0
}
