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

NOTIFY_CALLED=false
NOTIFY_RESULT=0
NOTIFY_ARGS=()
watchdog_check_dependencies() { return 0; }
watchdog_notify() {
  NOTIFY_CALLED=true
  NOTIFY_ARGS=("$@")
  return "$NOTIFY_RESULT"
}

watchdog_command notify-test > "$TEMP_DIR/success-output"
output="$(<"$TEMP_DIR/success-output")"
[[ "$NOTIFY_CALLED" == true ]] || { printf 'FAIL: notify-test did not invoke notification transport\n' >&2; exit 1; }
[[ "${NOTIFY_ARGS[0]}" == "[Docker Watchdog] Test notification" ]] || { printf 'FAIL: unexpected test notification title\n' >&2; exit 1; }
[[ "${NOTIFY_ARGS[1]}" == *"ntfy delivery is working."* ]] || { printf 'FAIL: test notification body is missing\n' >&2; exit 1; }
[[ "${NOTIFY_ARGS[2]}" == "4" && "${NOTIFY_ARGS[3]}" == "warning" ]] || { printf 'FAIL: configured ntfy priority/tags were not used\n' >&2; exit 1; }
[[ "$output" == *"SUCCESS: Test notification sent"* ]] || { printf 'FAIL: success message missing\n' >&2; exit 1; }
printf 'PASS: ntfy test command uses configured transport settings\n'

NOTIFY_CALLED=false
watchdog_cli ntfy-test > "$TEMP_DIR/alias-output"
output="$(<"$TEMP_DIR/alias-output")"
[[ "$NOTIFY_CALLED" == true && "$output" == *"SUCCESS: Test notification sent"* ]] || { printf 'FAIL: ntfy-test alias was not routed by the CLI\n' >&2; exit 1; }
printf 'PASS: ntfy-test CLI alias\n'

NOTIFY_CALLED=false
NTFY_ENABLED=false
if watchdog_command notify-test >/dev/null 2>&1; then
  printf 'FAIL: ntfy test command succeeded while notifications were disabled\n' >&2
  exit 1
fi
[[ "$NOTIFY_CALLED" == false ]] || { printf 'FAIL: disabled ntfy still invoked transport\n' >&2; exit 1; }
printf 'PASS: ntfy test command refuses disabled notifications\n'

NTFY_ENABLED=true
NOTIFY_RESULT=22
if watchdog_command ntfy-test >/dev/null 2>&1; then
  printf 'FAIL: ntfy test command ignored a transport failure\n' >&2
  exit 1
fi
printf 'PASS: ntfy test command propagates transport failures\n'

(
  source "$ROOT/src/integrations/ntfy/transport.sh"
  NTFY_SERVER="https://ntfy.example.test"
  NTFY_TOPIC="docker-watchdog-test"
  NTFY_TIMEOUT=5
  NTFY_TOKEN=
  NTFY_USERNAME=ci-user
  NTFY_PASSWORD=ci-password
  CURL_ARGS=()
  curl() {
    CURL_ARGS=("$@")
    return 0
  }
  watchdog_ntfy_publish "Basic Auth test" "test message" "4" "warning"
  [[ "${CURL_ARGS[*]}" == *"-u ci-user:ci-password"* ]] || {
    printf 'FAIL: ntfy Basic Auth credentials were not passed to curl\n' >&2
    exit 1
  }
)
printf 'PASS: ntfy test transport supports Basic Auth\n'
