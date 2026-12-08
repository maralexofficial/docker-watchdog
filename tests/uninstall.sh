#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

INSTALL_ROOT="$TEMP_DIR/opt/docker-watchdog-container"
BIN_DIR="$TEMP_DIR/bin"
SYSTEMD_DIR="$TEMP_DIR/systemd"
mkdir -p "$INSTALL_ROOT" "$BIN_DIR" "$SYSTEMD_DIR"
printf 'docker-watchdog:docker:v1\nsource=compose\nclient_user=docker-watchdog-container\nclient_group=docker-watchdog-container\nclient_user_created=false\nclient_group_created=false\n' > "$INSTALL_ROOT/.docker-watchdog-docker-install"
chmod 0600 "$INSTALL_ROOT/.docker-watchdog-docker-install"
printf 'services: {}\n' > "$INSTALL_ROOT/compose.container.yml"
printf 'WATCHDOG_CONTAINER_UID=10001\n' > "$INSTALL_ROOT/.container.env"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "$DOCKER_TEST_DOCKER_LOG"\n' > "$BIN_DIR/docker"
chmod 0755 "$BIN_DIR/docker"
ln -s "$INSTALL_ROOT/docker-uninstall.sh" "$BIN_DIR/docker-watchdog-container-uninstall"
touch "$INSTALL_ROOT/docker-uninstall.sh"

export DOCKER_TEST_DOCKER_LOG="$TEMP_DIR/docker.log"
export PATH="$BIN_DIR:$PATH"
export DOCKER_WATCHDOG_UNINSTALL_MODE=docker
export DOCKER_WATCHDOG_DOCKER_INSTALL_DIR="$INSTALL_ROOT"
export DOCKER_WATCHDOG_DOCKER_UNINSTALL_LINK="$BIN_DIR/docker-watchdog-container-uninstall"
export DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR"
export DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR"
export DOCKER_WATCHDOG_SYSTEMCTL_BIN="$BIN_DIR/systemctl"
export DOCKER_WATCHDOG_TEST_INSTALL=true

# A declined confirmation must leave all owned resources untouched.
printf 'NO\n' | bash "$ROOT/uninstall.sh" > "$TEMP_DIR/cancel.log"
[[ -d "$INSTALL_ROOT" ]] || { echo "FAIL: declined uninstall removed the installation" >&2; exit 1; }
[[ -L "$BIN_DIR/docker-watchdog-container-uninstall" ]] || { echo "FAIL: declined uninstall removed the command link" >&2; exit 1; }
[[ ! -s "$DOCKER_TEST_DOCKER_LOG" ]] || { echo "FAIL: declined uninstall invoked Docker" >&2; exit 1; }
printf 'PASS: Docker uninstall cancellation is non-destructive\n'

# Invalid ownership metadata must be rejected before Docker is called.
cp "$INSTALL_ROOT/.docker-watchdog-docker-install" "$TEMP_DIR/marker.valid"
printf 'untrusted-marker\\n' > "$INSTALL_ROOT/.docker-watchdog-docker-install"
if printf 'REMOVE\\n' | bash "$ROOT/uninstall.sh" >"$TEMP_DIR/invalid-marker.log" 2>&1; then
  echo "FAIL: Docker uninstaller accepted an invalid ownership marker" >&2
  exit 1
fi
grep -Fq 'ownership marker missing, unsafe or invalid' "$TEMP_DIR/invalid-marker.log" || { echo "FAIL: invalid Docker marker produced an unexpected error" >&2; exit 1; }
[[ -d "$INSTALL_ROOT" && ! -s "$DOCKER_TEST_DOCKER_LOG" ]] || { echo "FAIL: invalid marker triggered destructive Docker cleanup" >&2; exit 1; }
mv "$TEMP_DIR/marker.valid" "$INSTALL_ROOT/.docker-watchdog-docker-install"
printf 'PASS: Docker uninstall rejects invalid ownership markers without side effects\\n'

# Confirmed removal stops only the Compose project and removes its owned files/link.
printf 'REMOVE\n' | bash "$ROOT/uninstall.sh" > "$TEMP_DIR/remove.log"
[[ ! -e "$INSTALL_ROOT" ]] || { echo "FAIL: Docker installation directory remains" >&2; exit 1; }
[[ ! -e "$BIN_DIR/docker-watchdog-container-uninstall" ]] || { echo "FAIL: Docker uninstaller link remains" >&2; exit 1; }
grep -Fq 'down --remove-orphans' "$DOCKER_TEST_DOCKER_LOG" || { echo "FAIL: Compose project was not stopped" >&2; exit 1; }
printf 'PASS: Docker uninstall removes owned deployment and retains external resources\n'

# A second uninstall must fail closed and must not invoke Docker again.
docker_calls_before="$(wc -l < "$DOCKER_TEST_DOCKER_LOG")"
if printf 'REMOVE\\n' | bash "$ROOT/uninstall.sh" >"$TEMP_DIR/repeat.log" 2>&1; then
  echo "FAIL: repeated Docker uninstall unexpectedly succeeded" >&2
  exit 1
fi
docker_calls_after="$(wc -l < "$DOCKER_TEST_DOCKER_LOG")"
[[ "$docker_calls_before" == "$docker_calls_after" ]] || { echo "FAIL: repeated Docker uninstall invoked Docker after removal" >&2; exit 1; }
printf 'PASS: Docker uninstall repeat invocation fails closed\\n'
