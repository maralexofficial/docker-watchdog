#!/usr/bin/env bash

watchdog_watchtower_marker_path() {
  local key="$1" safe_key
  safe_key="$(printf '%s' "$key" | tr -c 'A-Za-z0-9_.-' '_')"
  printf '%s/%s.pre-update\\n' "$WATCHDOG_MAINTENANCE_DIR" "$safe_key"
}

watchdog_watchtower_maintenance_active() {
  local container_name="$1" marker modified_at now age
  marker="$(watchdog_watchtower_marker_path "$container_name")" || return 0
  [[ -f "$marker" ]] || return 1

  if ! modified_at="$(stat -c '%Y' -- "$marker" 2>/dev/null)" ||
    ! now="$(date +%s)"; then
    watchdog_log_error "Cannot validate Watchtower maintenance marker for $container_name; suppressing restart as a safety measure."
    return 0
  fi

  if (( modified_at > now )); then
    watchdog_log_warn "Watchtower maintenance marker for $container_name has a future timestamp; suppressing restart."
    return 0
  fi

  age=$((now - modified_at))
  if (( age > WATCHDOG_MAINTENANCE_TIMEOUT )); then
    if ! rm -f -- "$marker"; then
      watchdog_log_error "Stale Watchtower maintenance marker for $container_name cannot be removed; suppressing restart."
      return 0
    fi
    watchdog_log_warn "Expired Watchtower maintenance marker for $container_name was cleared after ${age}s."
    return 1
  fi

  return 0
}
