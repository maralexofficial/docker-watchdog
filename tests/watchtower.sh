#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

source "$ROOT/src/core/logger.sh"
source "$ROOT/src/core/errors.sh"
source "$ROOT/src/core/state.sh"
source "$ROOT/src/core/recovery.sh"
source "$ROOT/src/core/recovery_workflow.sh"
source "$ROOT/src/core/reports.sh"
source "$ROOT/src/core/container_monitor.sh"
source "$ROOT/src/integrations/watchtower/watchtower.sh"

export WATCHDOG_MAINTENANCE_DIR="$TEMP_DIR/maintenance"
export WATCHDOG_MAINTENANCE_TIMEOUT=2
export WATCHDOG_STATE_DIR="$TEMP_DIR/states"
export WATCHDOG_LOG_FILE="$TEMP_DIR/watchdog.log"
export WATCHDOG_TIMEZONE=UTC
export WATCHDOG_RESTART_MAX_ATTEMPTS=2
export WATCHDOG_RESTART_COOLDOWN=1
export WATCHDOG_RESTART_LABEL=watchdog.restart
export NTFY_PRIORITY=4 NTFY_TAGS=warning
mkdir -p "$WATCHDOG_STATE_DIR"

hook="$ROOT/src/integrations/watchtower/hook.sh"
"$hook" pre-update web_app
marker="$(watchdog_watchtower_marker_path web_app)"
[[ -f "$marker" && "$(<"$marker")" == "docker-watchdog-watchtower:v1:web_app" ]] || {
  printf 'FAIL: pre-update hook did not create a valid marker\n' >&2
  exit 1
}
watchdog_watchtower_maintenance_active web_app || {
  printf 'FAIL: valid pre-update marker was not detected\n' >&2
  exit 1
}
printf 'PASS: Watchtower pre-update hook creates a valid marker\n'

"$hook" pre-update web-app
"$hook" pre-update web_app
[[ "$(watchdog_watchtower_marker_path web-app)" != "$(watchdog_watchtower_marker_path web_app)" ]] || {
  printf 'FAIL: distinct Docker names mapped to the same marker\n' >&2
  exit 1
}
printf 'PASS: marker names are collision-safe for valid Docker names\n'

# Existing marker paths that are directories or FIFOs must fail closed.
rm -f -- "$marker"
mkdir "$marker"
if ! watchdog_watchtower_maintenance_active web_app; then
  printf 'FAIL: directory at marker path was treated as inactive\n' >&2
  exit 1
fi
rmdir "$marker"
mkfifo "$marker"
if ! watchdog_watchtower_maintenance_active web_app; then
  printf 'FAIL: FIFO at marker path was treated as inactive\n' >&2
  exit 1
fi
rm "$marker"
ln -s "$TEMP_DIR/nonexistent-target" "$marker"
if ! watchdog_watchtower_maintenance_active web_app; then
  printf 'FAIL: symlink at marker path was treated as inactive\n' >&2
  exit 1
fi
rm "$marker"
printf 'PASS: non-regular and symlinked markers fail closed\n'

if "$hook" pre-update ../escape >/dev/null 2>&1; then
  printf 'FAIL: hook accepted an invalid container name\n' >&2
  exit 1
fi
if watchdog_watchtower_marker_path ../escape >/dev/null 2>&1; then
  printf 'FAIL: marker path accepted an invalid container name\n' >&2
  exit 1
fi
printf 'PASS: invalid container names are rejected\n'

"$hook" post-update web_app
[[ ! -e "$marker" ]] || {
  printf 'FAIL: post-update hook did not remove the marker\n' >&2
  exit 1
}
[[ -f "$(watchdog_watchtower_marker_path web-app)" ]] || {
  printf 'FAIL: post-update hook removed another container marker\n' >&2
  exit 1
}
printf 'PASS: post-update hook clears only its container marker\n'

printf 'unexpected\n' > "$marker"
watchdog_watchtower_maintenance_active web_app || {
  printf 'FAIL: malformed marker did not fail closed\n' >&2
  exit 1
}
touch -d "@$(($(date +%s) - 5))" "$marker"
if watchdog_watchtower_maintenance_active web_app; then
  printf 'FAIL: expired marker remained active\n' >&2
  exit 1
fi
[[ ! -e "$marker" ]] || {
  printf 'FAIL: expired marker was not removed\n' >&2
  exit 1
}
printf 'PASS: malformed and expired marker handling\n'

rm -rf "$WATCHDOG_MAINTENANCE_DIR"
ln -s "$TEMP_DIR" "$WATCHDOG_MAINTENANCE_DIR"
if watchdog_watchtower_maintenance_active web_app; then
  printf 'PASS: symlinked maintenance directory fails closed\n'
else
  printf 'FAIL: symlinked maintenance directory was treated as inactive\n' >&2
  exit 1
fi
rm "$WATCHDOG_MAINTENANCE_DIR"
mkdir -p "$WATCHDOG_MAINTENANCE_DIR"

source "$ROOT/src/integrations/docker/docker.sh"
export WATCHDOG_BROKER_SOCKET="$TEMP_DIR/broker.sock"
export WATCHDOG_BROKER_CLIENT="$TEMP_DIR/broker-client.py"
export WATCHDOG_PYTHON_BIN="$TEMP_DIR/mock-broker-client"
: > "$WATCHDOG_BROKER_SOCKET"
: > "$WATCHDOG_BROKER_CLIENT"
cat > "$WATCHDOG_PYTHON_BIN" <<'BROKER'
#!/usr/bin/env bash
shift # broker_client.py
while (($#)); do
  case "$1" in --socket) shift 2 ;; *) break ;; esac
done
action="$1"; shift
[[ "$action" == inspect ]] || exit 64
container_id="$1"; shift
field=""
while (($#)); do
  if [[ "$1" == --field ]]; then field="$2"; shift 2; else shift; fi
done
[[ "${MOCK_INSPECT_FAIL:-false}" != true ]] || exit 1
case "$field" in
  status) printf '%s\\n' "${MOCK_STATUS:-running}" ;;
  health) printf '%s\\n' "${MOCK_HEALTH:-none}" ;;
  *) exit 64 ;;
esac
BROKER
chmod 0755 "$WATCHDOG_PYTHON_BIN"
export MOCK_STATUS MOCK_HEALTH MOCK_INSPECT_FAIL
for state in created exited restarting removing dead paused; do
  MOCK_STATUS="$state" MOCK_HEALTH=none
  [[ "$(watchdog_docker_container_state container-id)" == down ]] || {
    printf 'FAIL: Docker state %s was not classified as down\n' "$state" >&2
    exit 1
  }
done
MOCK_STATUS=running MOCK_HEALTH=unhealthy
[[ "$(watchdog_docker_container_state container-id)" == down ]] || { printf 'FAIL: unhealthy container was not down\n' >&2; exit 1; }
MOCK_STATUS=running MOCK_HEALTH=starting
[[ "$(watchdog_docker_container_state container-id)" == starting ]] || { printf 'FAIL: starting health state was not preserved\n' >&2; exit 1; }
MOCK_STATUS=running MOCK_HEALTH=healthy
[[ "$(watchdog_docker_container_state container-id)" == up ]] || { printf 'FAIL: healthy running container was not up\n' >&2; exit 1; }
MOCK_INSPECT_FAIL=true
[[ "$(watchdog_docker_container_state container-id)" == unknown ]] || { printf 'FAIL: inspect failure was not unknown\n' >&2; exit 1; }
printf 'PASS: Docker created/exited/restarting/removing/dead/paused/health lifecycle states\n'

unset MOCK_INSPECT_FAIL MOCK_STATUS MOCK_HEALTH
WATCHDOG_MAINTENANCE_TIMEOUT=900
UP_COUNT=0 DOWN_COUNT=0 UNKNOWN_COUNT=0 MAINTENANCE_COUNT=0
RESTART_ATTEMPT_COUNT=0 RESTART_EXHAUSTED_COUNT=0 CONTAINER_NAMES=""
MOCK_STATE=down MOCK_RESTARTS=0 MOCK_EVENTS=()
watchdog_docker_container_name() { printf 'api\n'; }
watchdog_docker_container_state() { printf '%s\n' "$MOCK_STATE"; }
watchdog_docker_container_label() { printf 'true\n'; }
watchdog_docker_restart() { ((MOCK_RESTARTS += 1)); return 0; }
watchdog_emit_event() { MOCK_EVENTS+=("$1:$2"); return 0; }
watchdog_report_record() { return 0; }
watchdog_report_record_recovery() { return 0; }
watchdog_report_maintenance_observe() { return 0; }

"$hook" pre-update api
watchdog_monitor_container container-id
[[ "$MOCK_RESTARTS" -eq 0 && "$MAINTENANCE_COUNT" -eq 1 && "${#MOCK_EVENTS[@]}" -eq 0 ]] || {
  printf 'FAIL: real Watchtower marker did not suppress recovery and alerts\n' >&2
  exit 1
}
"$hook" post-update api
MOCK_STATE=up
watchdog_monitor_container container-id
[[ "$UP_COUNT" -eq 1 ]] || {
  printf 'FAIL: monitoring did not resume after post-update hook\n' >&2
  exit 1
}
printf 'PASS: lifecycle hook integration suppresses and resumes monitoring\n'
