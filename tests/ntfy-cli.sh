#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

source "$ROOT/src/cli/commands.sh"
source "$ROOT/src/cli/main.sh"

export WATCHDOG_ROOT="$TEMP_DIR/project"
export WATCHDOG_TIMEZONE=UTC
export NTFY_ENABLED=true
export NTFY_SERVER="https://ntfy.example.test"
export NTFY_TOPIC="docker-watchdog-test"
export NTFY_PRIORITY=4
export NTFY_TAGS=warning
export SMTP_ENABLED=true
export SMTP_HOST="smtp.example.test"
export SMTP_PORT=587
export SMTP_TO="ops@example.test"
export SMTP_FROM="watchdog@example.test"

NTFY_CALLS=0
SMTP_CALLS=0
NTFY_RESULT=0
SMTP_RESULT=0
watchdog_check_dependencies() { return 0; }
watchdog_ntfy_notify() { ((NTFY_CALLS += 1)); NTFY_ARGS=("$@"); return "$NTFY_RESULT"; }
watchdog_smtp_notify() { ((SMTP_CALLS += 1)); SMTP_ARGS=("$@"); return "$SMTP_RESULT"; }

watchdog_command notify-test > "$TEMP_DIR/default-output"
output="$(<"$TEMP_DIR/default-output")"
[[ "$NTFY_CALLS" -eq 1 && "$SMTP_CALLS" -eq 1 ]] || { printf 'FAIL: default test must test every enabled channel\n' >&2; exit 1; }
[[ "$output" == *"SUCCESS: ntfy test notification"* && "$output" == *"SUCCESS: SMTP test email"* ]] || { printf 'FAIL: default test did not report both channel results\n' >&2; exit 1; }
[[ "${NTFY_ARGS[0]}" == "[Docker Watchdog] Test notification" && "${NTFY_ARGS[2]}" == "4" ]] || { printf 'FAIL: ntfy test arguments were not passed correctly\\n' >&2; exit 1; }
[[ "${SMTP_ARGS[0]}" == "[Docker Watchdog] Test notification" && "${SMTP_ARGS[1]}" == *"Docker Watchdog test notification."* ]] || { printf 'FAIL: SMTP test arguments were not passed correctly\\n' >&2; exit 1; }
printf 'PASS: generic notify-test tests all enabled channels\n'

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

NTFY_ENABLED=false
NTFY_CALLS=0; SMTP_CALLS=0
if watchdog_command notify-test ntfy >/dev/null 2>&1; then
  printf 'FAIL: explicitly requested disabled ntfy channel succeeded\n' >&2
  exit 1
fi
[[ "$NTFY_CALLS" -eq 0 && "$SMTP_CALLS" -eq 0 ]] || { printf 'FAIL: disabled ntfy invoked a transport\n' >&2; exit 1; }
printf 'PASS: disabled channel is rejected when explicitly requested\n'

SMTP_ENABLED=false
if watchdog_command notify-test >/dev/null 2>&1; then
  printf 'FAIL: notify-test succeeded with no enabled channels\n' >&2
  exit 1
fi
printf 'PASS: no-enabled-channel handling\n'

NTFY_ENABLED=true
SMTP_ENABLED=true
NTFY_RESULT=22
SMTP_RESULT=0
if watchdog_command notify-test all >/dev/null 2>&1; then
  printf 'FAIL: notify-test ignored a channel delivery failure\n' >&2
  exit 1
fi
printf 'PASS: generic test propagates channel delivery failures\n'

(
  source "$ROOT/src/integrations/ntfy/transport.sh"
  NTFY_SERVER="https://ntfy.example.test"
  NTFY_TOPIC="docker-watchdog-test"
  NTFY_TIMEOUT=5
  NTFY_TOKEN=
  NTFY_USERNAME=ci-user
  NTFY_PASSWORD=ci-password
  CURL_ARGS=()
  curl() { CURL_ARGS=("$@"); return 0; }
  watchdog_ntfy_publish "Basic Auth test" "test message" "4" "warning"
  [[ "${CURL_ARGS[*]}" == *"-u ci-user:ci-password"* ]] || {
    printf 'FAIL: ntfy Basic Auth credentials were not passed to curl\n' >&2
    exit 1
  }
)
printf 'PASS: ntfy transport supports Basic Auth\n'

(
  source "$ROOT/src/integrations/smtp/transport.sh"
  SMTP_HOST="smtp.example.test"
  SMTP_PORT=587
  SMTP_SECURITY=starttls
  SMTP_TIMEOUT=5
  SMTP_FROM="watchdog@example.test"
  SMTP_TO="ops@example.test, admin@example.test"
  SMTP_USERNAME=ci-user
  SMTP_PASSWORD=ci-password
  CURL_ARGS=()
  MAIL_CONTENT=
  curl() {
    CURL_ARGS=("$@")
    local i
    for ((i=0; i<${#CURL_ARGS[@]}; i++)); do
      if [[ "${CURL_ARGS[$i]}" == --upload-file ]]; then
        MAIL_CONTENT="$(<"${CURL_ARGS[$((i+1))]}")"
      fi
    done
    return 0
  }
  watchdog_smtp_publish "SMTP test" "message body"
  [[ "${CURL_ARGS[*]}" == *"--url smtp://smtp.example.test:587"* ]] || { printf 'FAIL: SMTP STARTTLS endpoint\n' >&2; exit 1; }
  [[ "${CURL_ARGS[*]}" == *"--ssl-reqd"* ]] || { printf 'FAIL: SMTP STARTTLS was not required\n' >&2; exit 1; }
  [[ "${CURL_ARGS[*]}" == *"--mail-from watchdog@example.test"* ]] || { printf 'FAIL: SMTP envelope sender\n' >&2; exit 1; }
  [[ "${CURL_ARGS[*]}" == *"--mail-rcpt ops@example.test"* && "${CURL_ARGS[*]}" == *"--mail-rcpt admin@example.test"* ]] || { printf 'FAIL: SMTP recipient list\n' >&2; exit 1; }
  [[ "${CURL_ARGS[*]}" == *"--user ci-user:ci-password"* ]] || { printf 'FAIL: SMTP authentication\n' >&2; exit 1; }
  [[ "$MAIL_CONTENT" == *"Subject: SMTP test"* && "$MAIL_CONTENT" == *"message body"* ]] || { printf 'FAIL: SMTP message content\n' >&2; exit 1; }
)
printf 'PASS: SMTP transport supports STARTTLS, authentication and multiple recipients\n'

(
  source "$ROOT/src/integrations/smtp/transport.sh"
  SMTP_HOST="smtp.example.test"
  SMTP_PORT=465
  SMTP_SECURITY=ssl
  SMTP_TIMEOUT=5
  SMTP_FROM="watchdog@example.test"
  SMTP_TO="ops@example.test"
  SMTP_USERNAME=
  SMTP_PASSWORD=
  CURL_ARGS=()
  curl() { CURL_ARGS=("$@"); return 0; }
  watchdog_smtp_publish "SSL test" "message"
  [[ "${CURL_ARGS[*]}" == *"--url smtps://smtp.example.test:465"* ]] || { printf 'FAIL: SMTP implicit TLS endpoint\n' >&2; exit 1; }
  [[ "${CURL_ARGS[*]}" != *"--ssl-reqd"* ]] || { printf 'FAIL: implicit TLS must not use STARTTLS option\n' >&2; exit 1; }
)
printf 'PASS: SMTP implicit TLS transport\n'

(
  source "$ROOT/bootstrap/config.sh"
  WATCHDOG_ROOT="$TEMP_DIR/config-root"
  WATCHDOG_DATA_DIR="$TEMP_DIR/config-root"
  NTFY_ENABLED=false
  SMTP_ENABLED=true
  SMTP_HOST=smtp.example.test
  SMTP_PORT=587
  SMTP_SECURITY=starttls
  SMTP_USERNAME=ci-user
  SMTP_PASSWORD=ci-password
  SMTP_FROM=watchdog@example.test
  SMTP_TO="ops@example.test, admin@example.test"
  SMTP_TIMEOUT=10
  watchdog_validate_config
  SMTP_SECURITY=invalid
  if watchdog_validate_config >/dev/null 2>&1; then
    printf 'FAIL: invalid SMTP security mode was accepted\n' >&2
    exit 1
  fi
)
printf 'PASS: SMTP configuration validation and multiple recipients\n'

(
  source "$ROOT/src/integrations/smtp/transport.sh"
  SMTP_HOST=smtp.example.test
  SMTP_PORT=587
  SMTP_SECURITY=starttls
  SMTP_TIMEOUT=5
  SMTP_FROM=watchdog@example.test
  SMTP_TO=ops@example.test
  SMTP_USERNAME=
  SMTP_PASSWORD=
  curl() { return 55; }
  if watchdog_smtp_publish "Failure test" "message"; then
    printf 'FAIL: SMTP transport failure was not propagated\n' >&2
    exit 1
  fi
)
printf 'PASS: SMTP transport failure propagation\n'
