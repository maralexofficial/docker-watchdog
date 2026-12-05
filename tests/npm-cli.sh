#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

export DOCKER_WATCHDOG_HOME="$TEMP_DIR/user-data"
help_output="$(node "$ROOT/bin/docker-watchdog.js" help 2>"$TEMP_DIR/first-run.log")"
[[ "$help_output" == *"Usage: docker-watchdog <command>"* ]] || {
  printf 'FAIL: npm launcher help output\n' >&2
  exit 1
}
[[ -f "$DOCKER_WATCHDOG_HOME/.env" ]] || {
  printf 'FAIL: npm launcher did not create first-run configuration\n' >&2
  exit 1
}
[[ "$(stat -c '%a' "$DOCKER_WATCHDOG_HOME")" == "700" ]] || {
  printf 'FAIL: generated data directory permissions are not 0700\\n' >&2
  exit 1
}
[[ "$(stat -c '%a' "$DOCKER_WATCHDOG_HOME/.env")" == "600" ]] || {
  printf 'FAIL: generated configuration permissions are not 0600\n' >&2
  exit 1
}
(
  export WATCHDOG_ROOT="$ROOT"
  export WATCHDOG_DATA_DIR="$DOCKER_WATCHDOG_HOME"
  export DOCKER_WATCHDOG_ENV="$DOCKER_WATCHDOG_HOME/.env"
  source "$ROOT/bootstrap/config.sh"
  watchdog_load_config
  watchdog_validate_config
  [[ "$WATCHDOG_STATE_DIR" == "$DOCKER_WATCHDOG_HOME/./var/states" ]]
  [[ "$WATCHDOG_LOG_FILE" == "$DOCKER_WATCHDOG_HOME/./var/watchdog.log" ]]
  [[ "$WATCHDOG_LOCK_FILE" == "$DOCKER_WATCHDOG_HOME/./var/watchdog.lock" ]]
  [[ "$WATCHDOG_MAINTENANCE_DIR" == "$DOCKER_WATCHDOG_HOME/./var/maintenance" ]]
) || {
  printf 'FAIL: npm runtime paths escaped the user data directory\\n' >&2
  exit 1
}
grep -q 'Created configuration:' "$TEMP_DIR/first-run.log" || {
  printf 'FAIL: first-run configuration notice is missing\n' >&2
  exit 1
}
version_output="$(node "$ROOT/bin/docker-watchdog.js" version 2>/dev/null)"
expected_version="$(<"$ROOT/VERSION")"
[[ "$version_output" == "$expected_version" ]] || {
  printf 'FAIL: npm launcher version does not match VERSION\n' >&2
  exit 1
}
[[ ! -e "$ROOT/var" ]] || {
  printf 'FAIL: npm launcher wrote runtime data into the package directory\n' >&2
  exit 1
}
printf 'PASS: npm launcher first-run configuration, permissions and version\n'
