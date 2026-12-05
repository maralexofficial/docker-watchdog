#!/usr/bin/env bash
watchdog_ntfy_publish() {
  local title="$1" message="$2" priority="$3" tags="$4"
  local url="${NTFY_SERVER%/}/$NTFY_TOPIC"
  local -a headers=( -H "Title: $title" -H "Priority: $priority" -H "Tags: $tags" )
  if [[ -n "${NTFY_TOKEN:-}" ]]; then
    headers+=( -H "Authorization: Bearer $NTFY_TOKEN" )
  elif [[ -n "${NTFY_USERNAME:-}" ]]; then
    headers+=( -u "$NTFY_USERNAME:${NTFY_PASSWORD:-}" )
  fi
  curl --fail --silent --show-error --max-time "$NTFY_TIMEOUT" "${headers[@]}" --data-binary "$message" "$url" >/dev/null
}
