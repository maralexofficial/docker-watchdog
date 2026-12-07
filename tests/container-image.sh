#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
IMAGE="${DOCKER_WATCHDOG_TEST_IMAGE:-docker-watchdog:p3-test}"
TEMP_DIR="$(mktemp -d)"
SOCKET_PATH="$TEMP_DIR/broker.sock"
SOCKET_PID=""
RUNNER_NAME="docker-watchdog-p3-runner-$(date +%s)-$RANDOM"

cleanup() {
  if [[ -n "$SOCKET_PID" ]]; then kill "$SOCKET_PID" 2>/dev/null || true; fi
  docker rm -f "$RUNNER_NAME" >/dev/null 2>&1 || true
  rm -rf -- "$TEMP_DIR"
}
trap cleanup EXIT

command -v docker >/dev/null 2>&1 || { printf 'Docker is required for container image tests.\n' >&2; exit 1; }
docker build --pull=false --tag "$IMAGE" "$ROOT"

image_user="$(docker image inspect --format '{{.Config.User}}' "$IMAGE")"
[[ "$image_user" == "10001:10001" ]] || { printf 'FAIL: unexpected image user: %s\n' "$image_user" >&2; exit 1; }

docker run --rm --entrypoint /bin/bash "$IMAGE" -Eeuc '
  [[ "$(id -u)" == 10001 ]]
  [[ "$(id -g)" == 10001 ]]
  [[ -x /opt/docker-watchdog/docker-watchdog ]]
  [[ -x /usr/local/bin/docker-watchdog-entrypoint ]]
  [[ -f /opt/docker-watchdog/src/integrations/docker/broker_client.py ]]
  [[ -f /opt/docker-watchdog/VERSION ]]
  [[ -f /run/docker-watchdog/broker.sock ]]
  [[ ! -s /opt/docker-watchdog/.env ]]
  [[ ! -e /var/run/docker.sock ]]
  ! command -v docker >/dev/null 2>&1
  [[ "$(stat -c "%U:%G" /opt/docker-watchdog/docker-watchdog)" == "root:root" ]]
  [[ "$(stat -c "%a" /opt/docker-watchdog/var)" == "750" ]]
'

mkdir -m 0777 "$TEMP_DIR/state" "$TEMP_DIR/log"
python3 "$ROOT/tests/container-broker-smoke.py" "$SOCKET_PATH" 10001 &
SOCKET_PID=$!
for _ in {1..50}; do
  [[ -S "$SOCKET_PATH" ]] && break
  sleep 0.1
done
[[ -S "$SOCKET_PATH" ]] || { printf 'FAIL: broker fixture did not create its socket.\n' >&2; exit 1; }
SOCKET_GID="$(stat -c '%g' "$SOCKET_PATH")"

docker run --rm --read-only --user 10001:10001 --userns host --group-add "$SOCKET_GID" \
  --tmpfs /tmp:rw,noexec,nosuid,nodev,size=16m \
  --mount "type=bind,src=$SOCKET_PATH,dst=/run/docker-watchdog/broker.sock,readonly" \
  --mount "type=bind,src=$TEMP_DIR/state,dst=/opt/docker-watchdog/var" \
  --mount "type=bind,src=$TEMP_DIR/log,dst=/opt/docker-watchdog/log" \
  --entrypoint /bin/bash "$IMAGE" -Eeuc '
    python3 /opt/docker-watchdog/src/integrations/docker/broker_client.py list --ids-only
    touch /opt/docker-watchdog/var/persistent-write-test /opt/docker-watchdog/log/log-write-test
    if touch /opt/docker-watchdog/immutable-write-test 2>/dev/null; then
      echo "FAIL: read-only image root accepted a write" >&2
      exit 1
    fi
  '
wait "$SOCKET_PID"
SOCKET_PID=""

# Container recreation and image-tag upgrade/rollback must retain the same host data.
docker run --rm --read-only --user 10001:10001 --userns host --group-add "$SOCKET_GID" \
  --tmpfs /tmp:rw,noexec,nosuid,nodev,size=16m \
  --mount "type=bind,src=$TEMP_DIR/state,dst=/opt/docker-watchdog/var" \
  --mount "type=bind,src=$TEMP_DIR/log,dst=/opt/docker-watchdog/log" \
  --entrypoint /bin/bash "$IMAGE" -Eeuc '
    [[ -f /opt/docker-watchdog/var/persistent-write-test ]]
    [[ -f /opt/docker-watchdog/log/log-write-test ]]
  '

docker tag "$IMAGE" "$IMAGE-upgrade-test"
docker run --rm --read-only --user 10001:10001 --userns host --group-add "$SOCKET_GID" \
  --tmpfs /tmp:rw,noexec,nosuid,nodev,size=16m \
  --mount "type=bind,src=$TEMP_DIR/state,dst=/opt/docker-watchdog/var" \
  --mount "type=bind,src=$TEMP_DIR/log,dst=/opt/docker-watchdog/log" \
  --entrypoint /bin/bash "$IMAGE-upgrade-test" -Eeuc '
    [[ -f /opt/docker-watchdog/var/persistent-write-test ]]
    [[ -f /opt/docker-watchdog/log/log-write-test ]]
  '

docker run --rm --read-only --user 10001:10001 --userns host --group-add "$SOCKET_GID" \
  --tmpfs /tmp:rw,noexec,nosuid,nodev,size=16m \
  --mount "type=bind,src=$TEMP_DIR/state,dst=/opt/docker-watchdog/var" \
  --mount "type=bind,src=$TEMP_DIR/log,dst=/opt/docker-watchdog/log" \
  --entrypoint /bin/bash "$IMAGE" -Eeuc '
    [[ -f /opt/docker-watchdog/var/persistent-write-test ]]
    [[ -f /opt/docker-watchdog/log/log-write-test ]]
  '
docker image rm "$IMAGE-upgrade-test" >/dev/null

mkdir -m 0777 "$TEMP_DIR/fakeapp"
: > "$TEMP_DIR/fakeapp/.env"
cat > "$TEMP_DIR/fakeapp/docker-watchdog" <<'FAKE'
#!/usr/bin/env bash
trap 'touch "$WATCHDOG_ROOT/term-received"; exit 0' TERM
touch "$WATCHDOG_ROOT/check-started"
while :; do sleep 1; done
FAKE
chmod 0755 "$TEMP_DIR/fakeapp/docker-watchdog"
docker run -d --name "$RUNNER_NAME" --read-only --user 10001:10001 --userns host \
  --mount "type=bind,src=$TEMP_DIR/fakeapp,dst=/fakeapp" \
  --env WATCHDOG_ROOT=/fakeapp --env WATCHDOG_CHECK_INTERVAL=10 "$IMAGE" >/dev/null
for _ in {1..50}; do
  [[ -f "$TEMP_DIR/fakeapp/check-started" ]] && break
  sleep 0.1
done
[[ -f "$TEMP_DIR/fakeapp/check-started" ]] || { printf 'FAIL: lifecycle runner did not start its check.\\n' >&2; exit 1; }
docker stop --time 5 "$RUNNER_NAME" >/dev/null
[[ -f "$TEMP_DIR/fakeapp/term-received" ]] || { printf 'FAIL: SIGTERM was not forwarded to the active check.\\n' >&2; exit 1; }
docker rm "$RUNNER_NAME" >/dev/null

docker compose --env-file "$ROOT/docker/container.env.example" \
  --file "$ROOT/compose.container.yml" config --quiet

printf 'PASS: container image builds and runs as non-root UID/GID 10001.\n'
printf 'PASS: runtime files are root-owned; Docker CLI and Docker socket are absent.\n'
printf 'PASS: read-only socket bind accepts the matching SO_PEERCRED UID.\n'
printf 'PASS: writable mounts work while the image root remains read-only.\n'
printf 'PASS: persistent data survives container recreation, image-tag upgrade and rollback.\n'
printf 'PASS: hardened Compose configuration is valid.\n'
