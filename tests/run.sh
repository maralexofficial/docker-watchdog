#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

pass() {
  printf 'PASS: %s\n' "$1"
}

cat > "$TEMP_DIR/valid.env" <<'ENV'
NTFY_ENABLED=false
NTFY_PRIORITY=4
NTFY_TIMEOUT=5
ENV

help_output="$(DOCKER_WATCHDOG_ENV="$TEMP_DIR/valid.env" "$ROOT/bin/watchdog" help)"
[[ "$help_output" == *"Usage: watchdog <command>"* ]] || fail "CLI help output"
pass "CLI help"

version_output="$(DOCKER_WATCHDOG_ENV="$TEMP_DIR/valid.env" "$ROOT/bin/watchdog" version)"
expected_version="$(<"$ROOT/VERSION")"
[[ "$version_output" == "$expected_version" ]] || fail "CLI version output"
pass "CLI version"

status_output="$(DOCKER_WATCHDOG_ENV="$TEMP_DIR/valid.env" "$ROOT/bin/watchdog" status)"
[[ "$status_output" == *"Config status: present"* ]] || fail "CLI status output"
[[ "$status_output" == *"Root: $ROOT"* ]] || fail "CLI project root resolution"
pass "CLI status and project root resolution"

set +e
unknown_output="$(DOCKER_WATCHDOG_ENV="$TEMP_DIR/valid.env" "$ROOT/bin/watchdog" not-a-command 2>&1)"
unknown_status=$?
set -e
[[ "$unknown_status" -eq 2 ]] || fail "Unknown command exit status"
[[ "$unknown_output" == *"Unknown command: not-a-command"* ]] || fail "Unknown command error"
pass "Unknown command handling"

cat > "$TEMP_DIR/invalid.env" <<'ENV'
NTFY_ENABLED=maybe
NTFY_PRIORITY=4
NTFY_TIMEOUT=5
ENV

if DOCKER_WATCHDOG_ENV="$TEMP_DIR/invalid.env" "$ROOT/bin/watchdog" status >/dev/null 2>&1; then
  fail "Invalid configuration was accepted"
fi
pass "Invalid configuration rejection"

# Exercise the HTTP transport without network access or real notifications.
(
  source "$ROOT/src/integrations/ntfy/transport.sh"
  NTFY_SERVER="https://ntfy.example.test/"
  NTFY_TOPIC="ci-topic"
  NTFY_TIMEOUT=5
  NTFY_TOKEN="ci-test-token"
  CURL_CALLED=false
  CURL_ARGS=()

  curl() {
    CURL_CALLED=true
    CURL_ARGS=("$@")
    return 0
  }

  watchdog_ntfy_publish "CI title" "CI message" "3" "white_check_mark"

  [[ "$CURL_CALLED" == true ]] || fail "ntfy transport did not invoke curl"
  [[ "${CURL_ARGS[*]}" == *"Authorization: Bearer ci-test-token"* ]] || fail "ntfy bearer token header"
  [[ "${CURL_ARGS[*]}" == *"https://ntfy.example.test/ci-topic"* ]] || fail "ntfy endpoint construction"
)
pass "ntfy HTTP transport with mocked curl"

printf '\nAll CI smoke tests passed.\n'
