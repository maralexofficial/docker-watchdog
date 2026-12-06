#!/usr/bin/env bash
watchdog_ntfy_publish() {
  local title="$1" message="$2" priority="$3" tags="$4"
  local auth_config_value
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
    [[ "$NTFY_TOKEN" != *[}
\\r'}
\\n']* ]] || { printf 'ERROR: ntfy token must not contain line breaks.\\n' >&2; return 2; }
    auth_config_value="Authorization: Bearer $NTFY_TOKEN"
    auth_config_value="${auth_config_value//\\\\/\\\\\\\\}"
    auth_config_value="${auth_config_value//\\"/\\\\"}"
    curl "${curl_args[@]}" --config <(printf 'header = "%s"\\n' "$auth_config_value") --data-binary "$message" "$url" >/dev/null
  elif [[ -n "${NTFY_USERNAME:-}" ]]; then
    [[ "$NTFY_USERNAME:$NTFY_PASSWORD" != *[}
\\r'}
\\n']* ]] || { printf 'ERROR: ntfy credentials must not contain line breaks.\\n' >&2; return 2; }
    auth_config_value="$NTFY_USERNAME:$NTFY_PASSWORD"
    auth_config_value="${auth_config_value//\\\\/\\\\\\\\}"
    auth_config_value="${auth_config_value//\\"/\\\\"}"
    curl "${curl_args[@]}" --config <(printf 'user = "%s"\\n' "$auth_config_value") --data-binary "$message" "$url" >/dev/null
  else
    curl "${curl_args[@]}" --data-binary "$message" "$url" >/dev/null
  fi
}
