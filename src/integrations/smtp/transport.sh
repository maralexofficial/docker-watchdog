#!/usr/bin/env bash
watchdog_smtp_publish() (
  local subject="$1" message="$2"
  local url mail_file recipient trimmed auth_config_value
  local -a recipients=() curl_args=()
  [[ "$subject" != *[$'\r'$'\n']* ]] || { printf 'ERROR: SMTP subject must not contain line breaks.\n' >&2; return 2; }
  [[ "$SMTP_FROM" != *[$'\r'$'\n']* ]] || { printf 'ERROR: SMTP_FROM must not contain line breaks.\n' >&2; return 2; }
  [[ "$SMTP_TO" != *[$'\r'$'\n']* ]] || { printf 'ERROR: SMTP_TO must not contain line breaks.\n' >&2; return 2; }
  if [[ -n "${SMTP_USERNAME:-}" && "$SMTP_USERNAME:$SMTP_PASSWORD" == *[$'\r'$'\n']* ]]; then
    printf 'ERROR: SMTP credentials must not contain line breaks.\n' >&2
    return 2
  fi
  IFS=',' read -r -a recipients <<< "$SMTP_TO"
  (("${#recipients[@]}" > 0)) || return 2
  for recipient in "${recipients[@]}"; do
    trimmed="${recipient#"${recipient%%[![:space:]]*}"}"
    trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
    [[ "$trimmed" =~ ^[^[:space:]@,]+@[^[:space:]@,]+$ ]] || {
      printf 'ERROR: SMTP_TO contains an invalid email address.\n' >&2
      return 2
    }
    curl_args+=(--mail-rcpt "$trimmed")
  done
  case "$SMTP_SECURITY" in
    starttls) url="smtp://$SMTP_HOST:$SMTP_PORT"; curl_args+=(--ssl-reqd) ;;
    ssl) url="smtps://$SMTP_HOST:$SMTP_PORT" ;;
    none) url="smtp://$SMTP_HOST:$SMTP_PORT" ;;
    *) printf 'ERROR: Unsupported SMTP security mode.\n' >&2; return 2 ;;
  esac
  umask 077
  mail_file="$(mktemp "${TMPDIR:-/tmp}/docker-watchdog-mail.XXXXXX")" || return 1
  trap 'rm -f -- "$mail_file"' EXIT
  chmod 0600 "$mail_file" || return 1
  {
    printf 'From: %s\r\n' "$SMTP_FROM"
    printf 'To: %s\r\n' "$SMTP_TO"
    printf 'Subject: %s\r\n' "$subject"
    printf 'Date: %s\r\n' "$(LC_ALL=C date -R)"
    printf 'MIME-Version: 1.0\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: 8bit\r\n\r\n'
    while IFS= read -r line || [[ -n "$line" ]]; do printf '%s\r\n' "$line"; done <<< "$message"
  } > "$mail_file" || return 1
  curl_args+=(--fail --silent --show-error --max-time "$SMTP_TIMEOUT" --mail-from "$SMTP_FROM" --upload-file "$mail_file")
  if [[ -n "${SMTP_USERNAME:-}" ]]; then
    auth_config_value="$SMTP_USERNAME:$SMTP_PASSWORD"
    auth_config_value="${auth_config_value//\\/\\\\}"
    auth_config_value="${auth_config_value//\"/\\\"}"
    printf 'user = "%s"\n' "$auth_config_value" | curl "${curl_args[@]}" --config - --url "$url"
  else
    curl "${curl_args[@]}" --url "$url"
  fi
)
