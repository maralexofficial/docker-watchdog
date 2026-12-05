#!/usr/bin/env bash
watchdog_ntfy_publish() {
  local title="$1" message="$2" priority="$3" tags="$4"
  local url="${NTFY_SERVER%/}/$NTFY_TOPIC"
  local -a curl_args=(
    --fail
    --silent
    --show-error
    --max-time "$NTFY_TIMEOUT"
    -H "Title: $title"
    -H "Priority: $priority"
    -H "Tags: $tags"
  )

  if [[ "$title" == *$'\n'* || "$title" == *$'\r'* || "$priority" == *[$'\n'$'\r']* || "$tags" == *[$'\n'$'\r']* ]]; then
    printf 'ERROR: ntfy title, priority and tags must not contain line breaks.\n' >&2
    return 2
  fi
  if [[ -n "${NTFY_TOKEN:-}" ]]; then
    curl_args+=( -H "Authorization: Bearer $NTFY_TOKEN" )
  elif [[ -n "${NTFY_USERNAME:-}" ]]; then
    curl_args+=( -u "$NTFY_USERNAME:${NTFY_PASSWORD:-}" )
  fi
  curl "${curl_args[@]}" --data-binary "$message" "$url" >/dev/null
}
