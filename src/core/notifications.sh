#!/usr/bin/env bash

watchdog_notify() {
  local title="$1" message="$2" priority="${3:-${NTFY_PRIORITY:-4}}" tags="${4:-${NTFY_TAGS:-warning}}"
  local failed=0
  if [[ "${NTFY_ENABLED:-false}" == true ]]; then
    watchdog_ntfy_notify "$title" "$message" "$priority" "$tags" || {
      printf 'ERROR: ntfy notification delivery failed.\n' >&2
      failed=1
    }
  fi
  if [[ "${SMTP_ENABLED:-false}" == true ]]; then
    watchdog_smtp_notify "$title" "$message" || {
      printf 'ERROR: SMTP notification delivery failed.\n' >&2
      failed=1
    }
  fi
  return "$failed"
}
