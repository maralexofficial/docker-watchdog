#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
IMAGE="${DOCKER_WATCHDOG_TEST_IMAGE:-docker-watchdog:p3-test}"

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
  [[ ! -s /opt/docker-watchdog/.env ]]
  [[ ! -e /var/run/docker.sock ]]
  ! command -v docker >/dev/null 2>&1
  [[ "$(stat -c "%U:%G" /opt/docker-watchdog/docker-watchdog)" == "root:root" ]]
  [[ "$(stat -c "%a" /opt/docker-watchdog/var)" == "750" ]]
'

docker compose --env-file "$ROOT/docker/container.env.example" \
  --file "$ROOT/compose.container.yml" config --quiet

printf 'PASS: container image builds and runs as non-root UID/GID 10001.\n'
printf 'PASS: runtime files are root-owned; Docker CLI and Docker socket are absent.\n'
printf 'PASS: hardened Compose configuration is valid.\n'
