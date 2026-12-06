#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
export ROOT
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
unset WATCHDOG_ROOT WATCHDOG_DATA_DIR || true
PACKAGE_VAR_EXISTED=false
[[ -e "$ROOT/var" ]] && PACKAGE_VAR_EXISTED=true

export DOCKER_WATCHDOG_HOME="$TEMP_DIR/user-data"
help_output="$(node "$ROOT/bin/docker-watchdog.js" help 2>"$TEMP_DIR/first-run.log")"
[[ "$help_output" == *"Usage: docker-watchdog <command>"* ]] || {
  printf 'FAIL: npm launcher help output\n' >&2
  exit 1
}
[[ -f "$DOCKER_WATCHDOG_HOME/.env" && -L "$DOCKER_WATCHDOG_HOME/bootstrap" && -L "$DOCKER_WATCHDOG_HOME/src" && -L "$DOCKER_WATCHDOG_HOME/.env.example" && -L "$DOCKER_WATCHDOG_HOME/VERSION" ]] || {
  printf 'FAIL: npm launcher did not create first-run configuration\n' >&2
  exit 1
}
[[ "$(stat -c '%a' "$DOCKER_WATCHDOG_HOME")" == "700" ]] || {
  printf 'FAIL: generated data directory permissions are not 0700\n' >&2
  exit 1
}
[[ "$(stat -c '%a' "$DOCKER_WATCHDOG_HOME/.env")" == "600" ]] || {
  printf 'FAIL: generated configuration permissions are not 0600\n' >&2
  exit 1
}
(
  export WATCHDOG_ROOT="$DOCKER_WATCHDOG_HOME"
  export WATCHDOG_DATA_DIR="$DOCKER_WATCHDOG_HOME"
  source "$ROOT/bootstrap/config.sh"
  watchdog_load_config
  watchdog_validate_config
  [[ "$WATCHDOG_STATE_DIR" == "$DOCKER_WATCHDOG_HOME/./var/states" ]]
  [[ "$WATCHDOG_LOG_FILE" == "$DOCKER_WATCHDOG_HOME/./var/watchdog.log" ]]
  [[ "$WATCHDOG_LOCK_FILE" == "$DOCKER_WATCHDOG_HOME/./var/watchdog.lock" ]]
  [[ "$WATCHDOG_MAINTENANCE_DIR" == "$DOCKER_WATCHDOG_HOME/./var/maintenance" ]]
) || {
  printf 'FAIL: npm runtime paths escaped the user data directory\n' >&2
  exit 1
}
grep -q 'Created project configuration:' "$TEMP_DIR/first-run.log" || {
  printf 'FAIL: first-run configuration notice is missing\n' >&2
  exit 1
}
if node "$ROOT/bin/docker-watchdog.js" check >"$TEMP_DIR/check-first.log" 2>&1; then
  printf 'FAIL: check was not blocked while the template remained untouched\n' >&2
  exit 1
else
  check_status=$?
fi
[[ "$check_status" -eq 2 ]] || {
  printf 'FAIL: first-run check returned unexpected status %s\n' "$check_status" >&2
  exit 1
}
grep -q 'untouched template' "$TEMP_DIR/check-first.log" || {
  printf 'FAIL: first-run check did not explain the configuration review requirement\n' >&2
  exit 1
}
version_output="$(node "$ROOT/bin/docker-watchdog.js" version 2>/dev/null)"
expected_version="$(<"$ROOT/VERSION")"
[[ "$version_output" == "$expected_version" ]] || {
  printf 'FAIL: npm launcher version does not match VERSION\n' >&2
  exit 1
}
if [[ "$PACKAGE_VAR_EXISTED" == false && -e "$ROOT/var" ]]; then
  printf 'FAIL: npm launcher wrote runtime data into the package directory\n' >&2
  exit 1
fi
printf 'PASS: npm launcher first-run configuration, permissions and version\n'

UNINSTALL_HOME="$TEMP_DIR/npm-uninstall-data"
mkdir -p "$UNINSTALL_HOME/var"
printf 'NTFY_TOKEN=keep-until-confirmed\n' > "$UNINSTALL_HOME/.env"
cat > "$TEMP_DIR/mock-npm" <<'NPM'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$MOCK_NPM_LOG"
NPM
chmod 0755 "$TEMP_DIR/mock-npm"
export MOCK_NPM_LOG="$TEMP_DIR/npm-uninstall.log"
printf 'NO\n' | DOCKER_WATCHDOG_HOME="$UNINSTALL_HOME" script -q -e -c 'node "$ROOT/bin/docker-watchdog-uninstall.js"' /dev/null >"$TEMP_DIR/npm-uninstall-cancel.log"
[[ -f "$UNINSTALL_HOME/.env" ]] || {
  printf 'FAIL: npm uninstaller deleted data without confirmation\n' >&2
  exit 1
}
printf 'REMOVE\n' | DOCKER_WATCHDOG_HOME="$UNINSTALL_HOME" DOCKER_WATCHDOG_NPM_BIN="$TEMP_DIR/mock-npm" script -q -e -c 'node "$ROOT/bin/docker-watchdog-uninstall.js"' /dev/null >"$TEMP_DIR/npm-uninstall-confirm.log"
[[ ! -e "$UNINSTALL_HOME" ]] || {
  printf 'FAIL: npm uninstaller left project data behind\n' >&2
  exit 1
}
grep -Fq 'uninstall --global @maralexofficial/docker-watchdog' "$MOCK_NPM_LOG" || {
  printf 'FAIL: npm uninstaller did not remove the global package\n' >&2
  exit 1
}
printf 'PASS: npm uninstaller confirmation, global package removal and project data cleanup\n'
