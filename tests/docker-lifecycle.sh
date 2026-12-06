#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
source "$ROOT/src/integrations/docker/docker.sh"
export WATCHDOG_DOCKER_BIN="$TMP/docker"
cat > "$WATCHDOG_DOCKER_BIN" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
 info) [[ "${MOCK_DAEMON_DOWN:-false}" != true ]] ;;
 ps) [[ "$*" == *"label=watchdog.enable=true"* ]] && printf 'id-running\nid-exited\n' ;;
 inspect)
  case "$3" in
   '{{.Name}}') printf '/%s\n' "${4#id-}" ;;
   '{{.State.Status}}') case "$4" in id-running) echo running;; id-created) echo created;; id-exited) echo exited;; id-restarting) echo restarting;; id-removing) echo removing;; id-dead) echo dead;; id-paused) echo paused;; *) echo running;; esac ;;
   '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}') echo "${MOCK_HEALTH:-none}" ;;
   *) echo true ;;
  esac
  [[ "${MOCK_INSPECT_FAIL:-}" != "$4" ]] ;;
 restart) [[ "$2" == id-running ]] ;;
 *) exit 64 ;;
esac
MOCK
chmod 0755 "$WATCHDOG_DOCKER_BIN"
export MOCK_HEALTH MOCK_INSPECT_FAIL MOCK_DAEMON_DOWN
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
if watchdog_docker_daemon_available; then echo "FAIL: daemon outage was not propagated" >&2; exit 1; fi
echo "PASS: Docker daemon, discovery, inspect, health, lifecycle and restart integration"
