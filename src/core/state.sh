#!/usr/bin/env bash

watchdog_state_path() {
  local key="$1" safe_key
  safe_key="$(printf '%s' "$key" | tr -c 'A-Za-z0-9_.-' '_')"
  printf '%s/%s.state\n' "$WATCHDOG_STATE_DIR" "$safe_key"
}
watchdog_state_get() {
  local path value=""
  path="$(watchdog_state_path "$1")" || return 1
  [[ -f "$path" ]] || return 1
  IFS= read -r value < "$path" || [[ -n "$value" ]] || return 1
  printf '%s\n' "$value"
}
watchdog_state_set() {
  local key="$1" value="$2" path temp_file
  if [[ -z "$key" || "$value" == *$'\n'* || "$value" == *$'\r'* ]]; then
    watchdog_error "State key must be non-empty and state values must be single-line."
    return 1
  fi
  path="$(watchdog_state_path "$key")" || return 1
  if ! mkdir -p -- "$WATCHDOG_STATE_DIR"; then
    watchdog_error "Cannot create state directory: $WATCHDOG_STATE_DIR"
    return 1
  fi
  temp_file="$(mktemp "$WATCHDOG_STATE_DIR/.state.XXXXXX")" || {
    watchdog_error "Cannot create temporary state file in $WATCHDOG_STATE_DIR"
    return 1
  }
  if ! printf '%s\n' "$value" > "$temp_file" || ! chmod 600 "$temp_file" || ! mv -f -- "$temp_file" "$path"; then
    rm -f -- "$temp_file"
    watchdog_error "Cannot persist state for key: $key"
    return 1
  fi
}
watchdog_state_remove() {
  local path
  path="$(watchdog_state_path "$1")" || return 1
  rm -f -- "$path"
}
