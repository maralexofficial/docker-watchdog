#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
source "$ROOT/src/core/logger.sh"
source "$ROOT/src/core/message_templates.sh"
source "$ROOT/src/cli/commands.sh"
source "$ROOT/src/cli/main.sh"
export WATCHDOG_ROOT="$TEMP_DIR/project" WATCHDOG_TIMEZONE=UTC
export NTFY_ENABLED=true NTFY_SERVER="https://ntfy.example.test" NTFY_TOPIC="docker-watchdog-test" NTFY_PRIORITY=4 NTFY_TAGS=warning
export SMTP_ENABLED=true SMTP_HOST="smtp.example.test" SMTP_PORT=587 SMTP_TO="ops@example.test" SMTP_FROM="watchdog@example.test"
export MONITORING_LOG_ENABLED=true MONITORING_LOG_FILE="$TEMP_DIR/monitoring.log"
NTFY_CALLS=0 SMTP_CALLS=0 NTFY_RESULT=0 SMTP_RESULT=0
watchdog_check_dependencies() { return 0; }
watchdog_ntfy_notify() { ((NTFY_CALLS += 1)); NTFY_ARGS=("$@"); return "$NTFY_RESULT"; }
watchdog_smtp_notify() { ((SMTP_CALLS += 1)); SMTP_ARGS=("$@"); return "$SMTP_RESULT"; }
watchdog_command notify-test > "$TEMP_DIR/default-output"
output="$(<"$TEMP_DIR/default-output")"
[[ "$NTFY_CALLS" -eq 1 && "$SMTP_CALLS" -eq 1 ]] || { printf 'FAIL: default test must test every enabled channel\n' >&2; exit 1; }
[[ "$output" == *"SUCCESS: monitoring log test"* && "$output" == *"SUCCESS: ntfy test notification"* && "$output" == *"SUCCESS: SMTP test email"* ]] || { printf 'FAIL: default test did not report every enabled output\n' >&2; exit 1; }
grep -Fq 'Docker Watchdog test notification' "$MONITORING_LOG_FILE" || { printf 'FAIL: default test did not write the shared template to monitoring log\n' >&2; exit 1; }
[[ "${NTFY_ARGS[0]}" == "[Docker Watchdog] Test notification" && "${NTFY_ARGS[2]}" == "4" ]] || { printf 'FAIL: ntfy test arguments were not passed correctly\n' >&2; exit 1; }
[[ "${SMTP_ARGS[0]}" == "[Docker Watchdog] Test notification" && "${SMTP_ARGS[1]}" == *"Container: not applicable (manual test)."* ]] || { printf 'FAIL: SMTP test did not use the shared template\n' >&2; exit 1; }
printf 'PASS: generic notify-test uses the shared template for all enabled channels\n'
NTFY_CALLS=0; SMTP_CALLS=0
watchdog_cli notify-test log > "$TEMP_DIR/log-output"
output="$(<"$TEMP_DIR/log-output")"
[[ "$NTFY_CALLS" -eq 0 && "$SMTP_CALLS" -eq 0 && "$output" == *"SUCCESS: monitoring log test"* ]] || { printf 'FAIL: monitoring-log-only test routing\n' >&2; exit 1; }
printf 'PASS: monitoring log-only CLI test\n'
NTFY_CALLS=0; SMTP_CALLS=0
watchdog_cli notify-test smtp > "$TEMP_DIR/smtp-output"
output="$(<"$TEMP_DIR/smtp-output")"
[[ "$NTFY_CALLS" -eq 0 && "$SMTP_CALLS" -eq 1 && "$output" == *"SUCCESS: SMTP test email"* ]] || { printf 'FAIL: SMTP-only test routing\n' >&2; exit 1; }
printf 'PASS: SMTP-only CLI test\n'
NTFY_CALLS=0; SMTP_CALLS=0
watchdog_cli notify-test ntfy > "$TEMP_DIR/ntfy-output"
output="$(<"$TEMP_DIR/ntfy-output")"
[[ "$NTFY_CALLS" -eq 1 && "$SMTP_CALLS" -eq 0 && "$output" == *"SUCCESS: ntfy test notification"* ]] || { printf 'FAIL: ntfy-only test routing\n' >&2; exit 1; }
printf 'PASS: ntfy-only CLI test\n'
NTFY_CALLS=0; SMTP_CALLS=0
watchdog_cli notify-test all >/dev/null
[[ "$NTFY_CALLS" -eq 1 && "$SMTP_CALLS" -eq 1 ]] || { printf 'FAIL: all selector did not test both channels\n' >&2; exit 1; }
printf 'PASS: explicit all selector\n'
MONITORING_LOG_ENABLED=false
if watchdog_command notify-test log >/dev/null 2>&1; then printf 'FAIL: explicitly requested disabled monitoring log succeeded\n' >&2; exit 1; fi
MONITORING_LOG_ENABLED=true
NTFY_ENABLED=false
NTFY_CALLS=0; SMTP_CALLS=0
if watchdog_command notify-test ntfy >/dev/null 2>&1; then printf 'FAIL: explicitly requested disabled ntfy channel succeeded\n' >&2; exit 1; fi
[[ "$NTFY_CALLS" -eq 0 && "$SMTP_CALLS" -eq 0 ]] || { printf 'FAIL: disabled ntfy invoked a transport\n' >&2; exit 1; }
printf 'PASS: disabled channel is rejected when explicitly requested\n'
SMTP_ENABLED=false
MONITORING_LOG_ENABLED=false
if watchdog_command notify-test >/dev/null 2>&1; then printf 'FAIL: notify-test succeeded with no enabled outputs\n' >&2; exit 1; fi
printf 'PASS: no-enabled-channel handling\n'
MONITORING_LOG_ENABLED=true NTFY_ENABLED=true SMTP_ENABLED=true NTFY_RESULT=22 SMTP_RESULT=0
if watchdog_command notify-test all >/dev/null 2>&1; then printf 'FAIL: notify-test ignored a channel delivery failure\n' >&2; exit 1; fi
printf 'PASS: generic test propagates channel delivery failures\n'
(
  source "$ROOT/src/integrations/ntfy/transport.sh"
  NTFY_SERVER="https://ntfy.example.test" NTFY_TOPIC="docker-watchdog-test" NTFY_TIMEOUT=5 NTFY_TOKEN="ci-test-token"
  NTFY_CONFIG_CAPTURE="$TEMP_DIR/ntfy-curl-config"
  NTFY_ARGS_CAPTURE="$TEMP_DIR/ntfy-curl-args"
  curl() {
    printf '%s\n' "$@" > "$NTFY_ARGS_CAPTURE"
    cat > "$NTFY_CONFIG_CAPTURE"
    return 0
  }
  watchdog_ntfy_publish "CI title" "CI message" "3" "white_check_mark"
  NTFY_AUTH_CONFIG="$(<"$NTFY_CONFIG_CAPTURE")"
  NTFY_ARGS_TEXT="$(<"$NTFY_ARGS_CAPTURE")"
  [[ "$NTFY_AUTH_CONFIG" == *"Authorization: Bearer ci-test-token"* && "$NTFY_ARGS_TEXT" != *"ci-test-token"* && "$NTFY_ARGS_TEXT" == *"--config"* && "$NTFY_ARGS_TEXT" == *"-"* ]] || { printf 'FAIL: ntfy bearer token must be supplied through curl stdin config, not argv\n' >&2; exit 1; }
)
printf 'PASS: ntfy bearer token transport\n'
(
  source "$ROOT/src/integrations/smtp/transport.sh"
  SMTP_HOST="smtp.example.test" SMTP_PORT=587 SMTP_SECURITY=starttls SMTP_TIMEOUT=5 SMTP_FROM="watchdog@example.test"
  SMTP_TO="ops@example.test, admin@example.test" SMTP_USERNAME=ci-user SMTP_PASSWORD=ci-password
  CURL_CAPTURE_ARGS_FILE="$TEMP_DIR/smtp-args"
  CURL_CAPTURE_CONFIG_FILE="$TEMP_DIR/smtp-curl-config"
  MAIL_CAPTURE_FILE="$TEMP_DIR/smtp-mail"
  MAIL_CAPTURE_MODE_FILE="$TEMP_DIR/smtp-mail-mode"
  MAIL_CAPTURE_PATH_FILE="$TEMP_DIR/smtp-mail-path"
  export CURL_CAPTURE_ARGS_FILE CURL_CAPTURE_CONFIG_FILE MAIL_CAPTURE_FILE MAIL_CAPTURE_MODE_FILE MAIL_CAPTURE_PATH_FILE
  curl() {
    local -a args=("$@")
    : > "$CURL_CAPTURE_ARGS_FILE"
    for arg in "${args[@]}"; do printf '%s\n' "$arg" >> "$CURL_CAPTURE_ARGS_FILE"; done
    local i
    for ((i=0; i<${#args[@]}; i++)); do
      if [[ "${args[$i]}" == --upload-file ]]; then
        printf '%s' "${args[$((i+1))]}" > "$MAIL_CAPTURE_PATH_FILE"
        cp -- "${args[$((i+1))]}" "$MAIL_CAPTURE_FILE"
        stat -c '%a' "${args[$((i+1))]}" > "$MAIL_CAPTURE_MODE_FILE"
      fi
    done
    cat > "$CURL_CAPTURE_CONFIG_FILE"
    return 0
  }
  watchdog_smtp_publish "SMTP test" "message body"
  CURL_ARGS_TEXT="$(<"$CURL_CAPTURE_ARGS_FILE")"
  MAIL_CONTENT="$(<"$MAIL_CAPTURE_FILE")"
  AUTH_CONFIG="$(<"$CURL_CAPTURE_CONFIG_FILE")"
  MAIL_MODE="$(<"$MAIL_CAPTURE_MODE_FILE")"
  MAIL_FILE="$(<"$MAIL_CAPTURE_PATH_FILE")"
  grep -Fxq -- "--url" "$CURL_CAPTURE_ARGS_FILE" && grep -Fxq -- "smtp://smtp.example.test:587" "$CURL_CAPTURE_ARGS_FILE" && grep -Fxq -- "--ssl-reqd" "$CURL_CAPTURE_ARGS_FILE" || { printf 'FAIL: SMTP STARTTLS endpoint/options\n' >&2; exit 1; }
  grep -Fxq -- "ops@example.test" "$CURL_CAPTURE_ARGS_FILE" && grep -Fxq -- "admin@example.test" "$CURL_CAPTURE_ARGS_FILE" || { printf 'FAIL: SMTP recipient list\n' >&2; exit 1; }
  [[ "$MAIL_CONTENT" == *"Subject: SMTP test"* && "$MAIL_CONTENT" == *"message body"* ]] || { printf 'FAIL: SMTP message content\n' >&2; exit 1; }
  [[ "$AUTH_CONFIG" == *'user = "ci-user:ci-password"'* ]] || { printf 'FAIL: SMTP credentials were not passed through curl stdin config\n' >&2; exit 1; }
  [[ "$CURL_ARGS_TEXT" != *"ci-password"* && "$CURL_ARGS_TEXT" == *"--config"* && "$MAIL_MODE" == "600" && ! -e "$MAIL_FILE" ]] || { printf 'FAIL: SMTP secret leaked to argv or temporary mail file was not secured and removed\n' >&2; exit 1; }
  curl() {
    local -a args=("$@")
    for ((i=0; i<${#args[@]}; i++)); do
      if [[ "${args[$i]}" == --upload-file ]]; then printf '%s' "${args[$((i+1))]}" > "$MAIL_CAPTURE_PATH_FILE"; fi
    done
    cat >/dev/null
    return 22
  }
  if watchdog_smtp_publish "SMTP failure test" "failure body"; then
    printf 'FAIL: SMTP transport failure was swallowed\n' >&2; exit 1
  fi
  MAIL_FILE="$(<"$MAIL_CAPTURE_PATH_FILE")"
  [[ ! -e "$MAIL_FILE" ]] || { printf 'FAIL: SMTP temporary file remained after curl failure\n' >&2; exit 1; }
)
printf 'PASS: SMTP STARTTLS, authentication and multiple recipients\n'
