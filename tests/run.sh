#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$1"; }
(
  source "$ROOT/bootstrap/config.sh"
  watchdog_error() { printf '%s\n' "$*" >&2; }
  export WATCHDOG_ROOT="$TEMP_DIR/config-parser"
  mkdir -p "$WATCHDOG_ROOT"
  cat > "$WATCHDOG_ROOT/.env" <<'ENV'
# comments and blank lines are supported
export WATCHDOG_LABEL="custom.label with spaces"
NTFY_TOKEN='token with spaces'
WATCHDOG_LOG_LEVEL=INFO # inline comment
ENV
  watchdog_load_config || fail "safe .env parser rejected valid values"
  [[ "$WATCHDOG_LABEL" == "custom.label with spaces" ]] || fail "quoted .env value was not preserved"
  [[ "$NTFY_TOKEN" == "token with spaces" ]] || fail "single-quoted .env value was not preserved"
  [[ "$WATCHDOG_LOG_LEVEL" == INFO ]] || fail "unquoted .env value/comment parsing"
  cat > "$WATCHDOG_ROOT/.env" <<'ENV'
NTFY_ENABLED=false
touch "$TEMP_DIR/config-parser/injected"
ENV
  if watchdog_load_config >/dev/null 2>&1; then fail "executable shell syntax in .env was accepted"; fi
  [[ ! -e "$WATCHDOG_ROOT/injected" ]] || fail ".env parser executed shell content"
  printf 'NTFY_ENABLED=false\n' > "$WATCHDOG_ROOT/real.env"
  ln -sf "$WATCHDOG_ROOT/real.env" "$WATCHDOG_ROOT/.env"
  if watchdog_load_config >/dev/null 2>&1; then fail ".env symlink was accepted"; fi
)
pass "configuration parser treats .env as data and rejects shell execution/symlinks"
TEST_PROJECT_ROOT="$TEMP_DIR/project-root"
mkdir -p "$TEST_PROJECT_ROOT"
ln -s "$ROOT/bootstrap" "$TEST_PROJECT_ROOT/bootstrap"
ln -s "$ROOT/src" "$TEST_PROJECT_ROOT/src"
ln -s "$ROOT/VERSION" "$TEST_PROJECT_ROOT/VERSION"
cp "$ROOT/docker-watchdog" "$TEST_PROJECT_ROOT/docker-watchdog"
chmod 755 "$TEST_PROJECT_ROOT/docker-watchdog"
cat > "$TEST_PROJECT_ROOT/.env" <<'ENV'
NTFY_ENABLED=false
NTFY_PRIORITY=4
NTFY_TIMEOUT=5
ENV
run_cli() {
  "$TEST_PROJECT_ROOT/docker-watchdog" "$@"
}
help_output="$(run_cli help)"
[[ "$help_output" == *"Usage: docker-watchdog <command>"* ]] || fail "CLI help output"
pass "CLI help"
version_output="$(run_cli version)"
expected_version="$(<"$ROOT/VERSION")"
[[ "$version_output" == "$expected_version" ]] || fail "CLI version output"
pass "CLI version"
status_output="$(run_cli status)"
[[ "$status_output" == *"Config status: present"* ]] || fail "CLI status output"
[[ "$status_output" == *"Root: $TEST_PROJECT_ROOT"* ]] || fail "CLI project root resolution"
pass "CLI status and project root resolution"
set +e
unknown_output="$(run_cli not-a-command 2>&1)"
unknown_status=$?
set -e
[[ "$unknown_status" -eq 2 ]] || fail "Unknown command exit status"
[[ "$unknown_output" == *"Unknown command: not-a-command"* ]] || fail "Unknown command error"
pass "Unknown command handling"
cat > "$TEST_PROJECT_ROOT/.env" <<'ENV'
NTFY_ENABLED=maybe
NTFY_PRIORITY=4
NTFY_TIMEOUT=5
ENV
if run_cli status >/dev/null 2>&1; then fail "Invalid configuration was accepted"; fi
pass "Invalid configuration rejection"
(
  source "$ROOT/src/integrations/ntfy/transport.sh"
  NTFY_SERVER="https://ntfy.example.test/"
  NTFY_TOPIC="ci-topic"
  NTFY_TIMEOUT=5
  NTFY_TOKEN="ci-test-token"
  NTFY_CONFIG_CAPTURE="$TEMP_DIR/ntfy-config"
  NTFY_ARGS_CAPTURE="$TEMP_DIR/ntfy-args"
  curl() {
    printf '%s\n' "$@" > "$NTFY_ARGS_CAPTURE"
    cat > "$NTFY_CONFIG_CAPTURE"
    return 0
  }
  watchdog_ntfy_publish "CI title" "CI message" "3" "white_check_mark"
  NTFY_AUTH_CONFIG="$(<"$NTFY_CONFIG_CAPTURE")"
  NTFY_ARGS_TEXT="$(<"$NTFY_ARGS_CAPTURE")"
  [[ "$NTFY_AUTH_CONFIG" == *"Authorization: Bearer ci-test-token"* ]] || fail "ntfy bearer token config"
  [[ "$NTFY_ARGS_TEXT" != *"ci-test-token"* ]] || fail "ntfy bearer token leaked into process arguments"
  [[ "$NTFY_ARGS_TEXT" == *"--config"* && "$NTFY_ARGS_TEXT" == *"-"* ]] || fail "ntfy curl stdin config option"
  [[ "$NTFY_ARGS_TEXT" == *"https://ntfy.example.test/ci-topic"* ]] || fail "ntfy endpoint construction"
)
pass "ntfy HTTP transport with mocked curl"
(
  source "$ROOT/src/core/logger.sh"
  source "$ROOT/src/core/errors.sh"
  source "$ROOT/src/core/lock.sh"
  source "$ROOT/src/core/state.sh"
  export WATCHDOG_TIMEZONE=UTC
  export WATCHDOG_LOG_FILE="$TEMP_DIR/core/watchdog.log"
  export WATCHDOG_STATE_DIR="$TEMP_DIR/core/states"
  export WATCHDOG_LOCK_FILE="$TEMP_DIR/core/watchdog.lock"
  watchdog_log_info "core logger test" >/dev/null
  grep -q '\[INFO\] core logger test' "$WATCHDOG_LOG_FILE" || fail "logger did not persist INFO message"
  watchdog_error "core error test" >/dev/null
  grep -q '\[ERROR\] core error test' "$WATCHDOG_LOG_FILE" || fail "error helper did not persist ERROR message"
  pass "central logger and error helper"
  watchdog_state_set "api/container" "up" || fail "state write"
  [[ "$(watchdog_state_get "api/container")" == "up" ]] || fail "state read"
  [[ -f "$WATCHDOG_STATE_DIR/api_container.state" ]] || fail "state key sanitization"
  [[ "$(stat -c '%a' "$WATCHDOG_STATE_DIR/api_container.state")" == "600" ]] || fail "state file permissions"
  if find "$WATCHDOG_STATE_DIR" -maxdepth 1 -name '.state.*' -print -quit | grep -q .; then fail "temporary state file was left behind"; fi
  watchdog_state_set "api/container" "down" || fail "atomic state update"
  [[ "$(watchdog_state_get "api/container")" == "down" ]] || fail "updated state read"
  watchdog_state_remove "api/container" || fail "state remove"
  if watchdog_state_get "api/container" >/dev/null 2>&1; then fail "removed state still exists"; fi
  pass "atomic state read/write/remove"
  watchdog_lock_acquire || fail "lock acquire"
  if flock -n "$WATCHDOG_LOCK_FILE" -c true >/dev/null 2>&1; then fail "second process acquired an already-held lock"; fi
  watchdog_lock_release || fail "lock release"
  flock -n "$WATCHDOG_LOCK_FILE" -c true || fail "lock remained held after release"
  pass "process lock contention and release"
)
(
  source "$ROOT/src/core/logger.sh"
  source "$ROOT/src/core/errors.sh"
  source "$ROOT/src/integrations/docker/docker.sh"
  export WATCHDOG_LOG_FILE="$TEMP_DIR/docker/watchdog.log"
  mkdir -p "$TEMP_DIR/docker"
  cat > "$TEMP_DIR/docker/mock-docker" <<'DOCKER'
#!/usr/bin/env bash
case "$1" in
  info) [[ "${MOCK_DOCKER_FAIL_INFO:-false}" != true ]] ;;
  ps) [[ "$*" == *"label=watchdog.enable=true"* ]] && printf 'container-123\n' ;;
  inspect)
    format="$3"
    case "$format" in
      '{{.Name}}') printf '/web\n' ;;
      '{{.State.Status}}') printf 'running\n' ;;
      '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}') printf 'healthy\n' ;;
      *) printf 'true\n' ;;
    esac
    ;;
  restart) [[ "$2" == container-123 ]] ;;
  *) exit 64 ;;
esac
DOCKER
  chmod +x "$TEMP_DIR/docker/mock-docker"
  WATCHDOG_DOCKER_BIN="$TEMP_DIR/docker/mock-docker"
  [[ "$(watchdog_docker_list_monitored watchdog.enable)" == "container-123" ]] || fail "Docker monitored-container query"
  [[ "$(watchdog_docker_container_name container-123)" == "web" ]] || fail "Docker container name inspection"
  [[ "$(watchdog_docker_container_state container-123)" == "up" ]] || fail "Docker container state inspection"
  [[ "$(watchdog_docker_container_label container-123 watchdog.restart)" == "true" ]] || fail "Docker label inspection"
  watchdog_docker_daemon_available || fail "Docker daemon availability"
  watchdog_docker_restart container-123 || fail "Docker restart command"
  export MOCK_DOCKER_FAIL_INFO=true
  if watchdog_docker_daemon_available; then fail "Docker daemon failure was not propagated"; fi
  pass "Docker integration adapter with mocked CLI"
)
(
  source "$ROOT/src/core/logger.sh"
  source "$ROOT/src/integrations/watchtower/watchtower.sh"
  export WATCHDOG_MAINTENANCE_DIR="$TEMP_DIR/maintenance"
  export WATCHDOG_MAINTENANCE_TIMEOUT=2
  export WATCHDOG_LOG_FILE="$TEMP_DIR/watchtower/watchdog.log"
  mkdir -p "$WATCHDOG_MAINTENANCE_DIR" "$TEMP_DIR/watchtower"
  marker="$(watchdog_watchtower_marker_path "web_app")"
  [[ "$marker" == "$WATCHDOG_MAINTENANCE_DIR/web_app.pre-update" ]] || fail "Watchtower marker path"
  printf '%s\n' "docker-watchdog-watchtower:v1:web_app" > "$marker"
  watchdog_watchtower_maintenance_active "web_app" || fail "active Watchtower maintenance marker was ignored"
  touch -d "@$(($(date +%s) - 5))" "$marker"
  if watchdog_watchtower_maintenance_active "web_app"; then fail "expired Watchtower marker remained active"; fi
  [[ ! -e "$marker" ]] || fail "expired Watchtower marker was not removed"
  pass "Watchtower maintenance marker lifecycle and timeout"
)
(
  source "$ROOT/src/core/logger.sh"
  source "$ROOT/src/core/errors.sh"
  export WATCHDOG_TIMEZONE=UTC
  export WATCHDOG_LOG_FILE="$TEMP_DIR/error-handling/watchdog.log"
  mkdir -p "$TEMP_DIR/error-handling"
  error_output="$TEMP_DIR/error-handling/stderr"
  watchdog_error "visible test error" 2>"$error_output"
  grep -q '\[ERROR\].*visible test error' "$error_output" || fail "errors must be visible on stderr"
  grep -q '\[ERROR\].*visible test error' "$WATCHDOG_LOG_FILE" || fail "errors must be persisted in the log"
  pass "errors are visible on stderr and persisted"
)
set +e
(
  source "$ROOT/src/core/logger.sh"
  source "$ROOT/src/core/errors.sh"
  export WATCHDOG_TIMEZONE=UTC
  export WATCHDOG_LOG_FILE="$TEMP_DIR/error-handling/trap.log"
  mkdir -p "$TEMP_DIR/error-handling"
  set -Ee
  watchdog_install_error_trap
  false
) >"$TEMP_DIR/error-handling/trap.stdout" 2>"$TEMP_DIR/error-handling/trap.stderr"
trap_status=$?
set -e
[[ "$trap_status" -eq 1 ]] || fail "unexpected command failure exit status"
grep -q 'Unexpected command failure' "$TEMP_DIR/error-handling/trap.stderr" || fail "unexpected command failure diagnostic"
if grep -q 'false' "$TEMP_DIR/error-handling/trap.stderr"; then fail "error trap must not expose raw command text"; fi
pass "unexpected command failures are reported without exposing command text"

printf '\nAll CI smoke tests passed.\n'

bash "$ROOT/tests/recovery.sh"
bash "$ROOT/tests/monitoring.sh"
bash "$ROOT/tests/watchtower.sh"

bash "$ROOT/tests/reports.sh"
bash "$ROOT/tests/logging.sh"
bash "$ROOT/tests/smtp.sh"
bash "$ROOT/tests/docker-lifecycle.sh"
bash "$ROOT/tests/security-regression.sh"

bash "$ROOT/tests/install.sh"

bash "$ROOT/tests/ntfy-cli.sh"
bash "$ROOT/tests/report-cli.sh"

bash "$ROOT/tests/events.sh"
bash "$ROOT/tests/release.sh"
