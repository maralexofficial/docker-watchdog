#!/usr/bin/env bash
set -Eeuo pipefail
docker_lifecycle_error() {
  local rc=$?
  printf 'FAIL: docker lifecycle test line %s: %s (exit %s)\\n' "${BASH_LINENO[0]:-$LINENO}" "$BASH_COMMAND" "$rc" >&2
  exit "$rc"
}
trap docker_lifecycle_error ERR
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
source "$ROOT/src/integrations/docker/docker.sh"
export WATCHDOG_BROKER_SOCKET="$TMP/broker.sock"
export WATCHDOG_BROKER_CLIENT="$TMP/client.py"
touch "$WATCHDOG_BROKER_CLIENT" "$WATCHDOG_BROKER_SOCKET"
export WATCHDOG_PYTHON_BIN="$TMP/python-mock"
cat > "$WATCHDOG_PYTHON_BIN" <<'MOCK'
#!/usr/bin/env bash
shift # broker_client.py
while (($#)); do
  case "$1" in --socket) shift 2 ;; *) break ;; esac
done
action="$1"; shift
case "$action" in
 list) [[ "${1:-}" == --ids-only ]] || exit 64; shift; [[ "${MOCK_DAEMON_DOWN:-false}" != true ]] && printf 'id-running\nid-exited\n' ;;
 inspect)
  id="$1"; shift
  field=""
  while (($#)); do [[ "$1" == --field ]] && { field="$2"; shift 2; } || shift; done
  [[ "${MOCK_INSPECT_FAIL:-}" != "$id" ]] || exit 1
  case "$field" in
   name) printf '%s\n' "${id#id-}" ;;
   status) case "$id" in id-created) echo created;; id-exited) echo exited;; id-restarting) echo restarting;; id-removing) echo removing;; id-dead) echo dead;; id-paused) echo paused;; *) echo running;; esac ;;
   health) echo "${MOCK_HEALTH:-none}" ;;
   restart_allowed) echo true ;;
   *) exit 2 ;;
  esac ;;
 restart) [[ "$1" == id-running ]] ;;
 *) exit 64 ;;
esac
MOCK
chmod 0755 "$WATCHDOG_PYTHON_BIN"
export MOCK_HEALTH MOCK_INSPECT_FAIL MOCK_DAEMON_DOWN
WATCHDOG_LABEL=watchdog.enable
WATCHDOG_RESTART_LABEL=watchdog.restart
watchdog_docker_daemon_available
[[ "$(watchdog_docker_list_monitored watchdog.enable)" == $'id-running\nid-exited' ]]
[[ "$(watchdog_docker_container_name id-running)" == running ]]
[[ "$(watchdog_docker_container_label id-running watchdog.restart)" == true ]]
watchdog_docker_restart id-running
for state in created exited restarting removing dead paused; do [[ "$(watchdog_docker_container_state "id-$state")" == down ]]; done
MOCK_HEALTH=unhealthy; [[ "$(watchdog_docker_container_state id-running)" == down ]]
MOCK_HEALTH=starting; [[ "$(watchdog_docker_container_state id-running)" == starting ]]
MOCK_HEALTH=healthy; [[ "$(watchdog_docker_container_state id-running)" == up ]]
unset MOCK_HEALTH; MOCK_INSPECT_FAIL=id-running; [[ "$(watchdog_docker_container_state id-running)" == unknown ]]
unset MOCK_INSPECT_FAIL; MOCK_DAEMON_DOWN=true
if watchdog_docker_daemon_available; then echo "FAIL: broker outage was not propagated" >&2; exit 1; fi
echo "PASS: broker adapter, discovery, inspect, health, lifecycle and restart integration"
