#!/usr/bin/env bash
set -Eeuo pipefail

# One-command host setup for the isolated Docker Watchdog application container.
SOURCE_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
INSTALL_ROOT="${DOCKER_WATCHDOG_DOCKER_INSTALL_DIR:-/opt/docker-watchdog-container}"
CLIENT_USER="docker-watchdog-container"
CLIENT_GROUP="docker-watchdog-container"
CONTAINER_UID="${WATCHDOG_CONTAINER_UID:-10001}"
CONTAINER_GID="${WATCHDOG_CONTAINER_GID:-10001}"
BROKER_GROUP="docker-watchdog"
RUNTIME_DIR="${DOCKER_WATCHDOG_RUNTIME_DIR:-/run/docker-watchdog}"
BROKER_SOCKET="$RUNTIME_DIR/broker.sock"

info() { printf '[INFO] %s\n' "$*"; }
success() { printf '[ OK ] %s\n' "$*"; }
fail() { printf '[FAIL] %s\n' "$*" >&2; exit 1; }

[[ "$(uname -s)" == Linux ]] || fail "Docker Watchdog container setup supports Linux hosts only."
[[ "$(id -u)" -eq 0 ]] || fail "Run this setup as root: sudo bash docker-setup.sh"
[[ "$INSTALL_ROOT" == /* && "$INSTALL_ROOT" != "/" && "$INSTALL_ROOT" != "/opt" ]] || fail "Unsafe Docker installation path: $INSTALL_ROOT"
[[ "${INSTALL_ROOT##*/}" == "docker-watchdog-container" ]] || fail "Docker installation directory must be named docker-watchdog-container."
[[ "$CONTAINER_UID" =~ ^[0-9]+$ && "$CONTAINER_GID" =~ ^[0-9]+$ ]] || fail "Container UID and GID must be numeric."
(( CONTAINER_UID >= 1000 && CONTAINER_UID <= 2147483647 )) || fail "Container UID must be between 1000 and 2147483647."
(( CONTAINER_GID >= 1000 && CONTAINER_GID <= 2147483647 )) || fail "Container GID must be between 1000 and 2147483647."

for cmd in docker getent groupadd useradd install tar readlink ln stat systemctl grep awk; do
  command -v "$cmd" >/dev/null 2>&1 || fail "Required command not found: $cmd"
done
docker compose version >/dev/null 2>&1 || fail "Docker Compose v2 plugin is required (docker compose)."
docker info >/dev/null 2>&1 || fail "Docker Engine is unavailable. Start Docker and retry."

# The current broker service has one authorized client UID. Do not silently
# repoint an existing system/npm broker to the container identity (or vice versa).
BROKER_MARKER="${DOCKER_WATCHDOG_BROKER_MARKER:-/usr/libexec/docker-watchdog/.docker-watchdog-broker}"
if [[ -e "$BROKER_MARKER" || -L "$BROKER_MARKER" ]]; then
  [[ -f "$BROKER_MARKER" && ! -L "$BROKER_MARKER" && "$(stat -c '%u:%a' "$BROKER_MARKER")" == "0:600" ]] || fail "An existing broker ownership marker is unsafe; refusing to change broker identity."
  [[ "$(head -n 1 "$BROKER_MARKER")" == "docker-watchdog:broker:v1" ]] || fail "An existing broker ownership marker is invalid."
  existing_client="$(awk -F= '$1 == "client_user" { print substr($0, index($0, "=") + 1) }' "$BROKER_MARKER")"
  [[ "$existing_client" == "$CLIENT_USER" ]] || fail "The restricted broker is already assigned to '$existing_client'. The current broker supports one client identity; remove that installation cleanly before using the Docker installation path."
fi

[[ -f "$SOURCE_ROOT/Dockerfile" && -f "$SOURCE_ROOT/compose.container.yml" && -f "$SOURCE_ROOT/docker/entrypoint.sh" ]] || fail "Run this script from a complete Docker Watchdog source checkout."
[[ -f "$SOURCE_ROOT/.env.example" && -f "$SOURCE_ROOT/bootstrap/broker.sh" ]] || fail "Required runtime or broker setup files are missing."
[[ ! -L "$INSTALL_ROOT" ]] || fail "Refusing a symlinked installation directory: $INSTALL_ROOT"
if [[ -e "$INSTALL_ROOT" ]]; then
  [[ -d "$INSTALL_ROOT" ]] || fail "Installation path exists but is not a directory."
  [[ -f "$INSTALL_ROOT/.docker-watchdog-docker-install" && ! -L "$INSTALL_ROOT/.docker-watchdog-docker-install" ]] || fail "Refusing to adopt an existing directory without the Docker installation marker."
fi

if getent passwd "$CONTAINER_UID" >/dev/null 2>&1; then
  existing_user="$(getent passwd "$CONTAINER_UID" | cut -d: -f1)"
  [[ "$existing_user" == "$CLIENT_USER" ]] || fail "UID $CONTAINER_UID is already assigned to '$existing_user'. Set WATCHDOG_CONTAINER_UID to an unused UID."
fi
if getent group "$CONTAINER_GID" >/dev/null 2>&1; then
  existing_group="$(getent group "$CONTAINER_GID" | cut -d: -f1)"
  [[ "$existing_group" == "$CLIENT_GROUP" ]] || fail "GID $CONTAINER_GID is already assigned to '$existing_group'. Set WATCHDOG_CONTAINER_GID to an unused GID."
fi

info "Preparing isolated Docker installation at $INSTALL_ROOT"
CLIENT_GROUP_CREATED=false
CLIENT_USER_CREATED=false
existing_marker="$INSTALL_ROOT/.docker-watchdog-docker-install"
if [[ -f "$existing_marker" && ! -L "$existing_marker" && "$(head -n 1 "$existing_marker")" == "docker-watchdog:docker:v1" ]]; then
  while IFS='=' read -r key value; do
    case "$key:$value" in
      client_group_created:true) CLIENT_GROUP_CREATED=true ;;
      client_user_created:true) CLIENT_USER_CREATED=true ;;
    esac
  done < "$existing_marker"
fi
install -d -o root -g root -m 0755 "$INSTALL_ROOT"
SOURCE_REAL="$(cd -- "$SOURCE_ROOT" && pwd -P)"
INSTALL_REAL="$(cd -- "$INSTALL_ROOT" && pwd -P)"
[[ "$INSTALL_REAL" == "$INSTALL_ROOT" ]] || fail "Installation path resolves through a symlink."
if [[ "$SOURCE_REAL" != "$INSTALL_REAL" ]]; then
  tar -C "$SOURCE_ROOT" --exclude=.git --exclude=.env --exclude=.container.env --exclude=var --exclude=log -cf - . | tar -C "$INSTALL_ROOT" -xf -
fi
printf 'docker-watchdog:docker:v1\nsource=compose\n' > "$INSTALL_ROOT/.docker-watchdog-docker-install"
chown root:root "$INSTALL_ROOT/.docker-watchdog-docker-install"
chmod 0600 "$INSTALL_ROOT/.docker-watchdog-docker-install"

if ! getent group "$CLIENT_GROUP" >/dev/null 2>&1; then
  groupadd --system --gid "$CONTAINER_GID" "$CLIENT_GROUP"
  CLIENT_GROUP_CREATED=true
fi
if ! id "$CLIENT_USER" >/dev/null 2>&1; then
  useradd --system --uid "$CONTAINER_UID" --gid "$CLIENT_GROUP" --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$CLIENT_USER"
  CLIENT_USER_CREATED=true
fi
[[ "$(id -u "$CLIENT_USER")" == "$CONTAINER_UID" && "$(id -g "$CLIENT_USER")" == "$CONTAINER_GID" ]] || fail "Existing Docker client account UID/GID does not match the requested container identity."

# Persist ownership immediately so a later setup failure can still be cleaned
# up without guessing whether these accounts pre-dated Docker Watchdog.
printf 'docker-watchdog:docker:v1\nsource=compose\nclient_user=%s\nclient_group=%s\nclient_user_created=%s\nclient_group_created=%s\n' \
  "$CLIENT_USER" "$CLIENT_GROUP" "$CLIENT_USER_CREATED" "$CLIENT_GROUP_CREATED" > "$INSTALL_ROOT/.docker-watchdog-docker-install"
chown root:root "$INSTALL_ROOT/.docker-watchdog-docker-install"
chmod 0600 "$INSTALL_ROOT/.docker-watchdog-docker-install"

install -d -o "$CLIENT_USER" -g "$CLIENT_GROUP" -m 0750 "$INSTALL_ROOT/var" "$INSTALL_ROOT/var/states" "$INSTALL_ROOT/var/maintenance" "$INSTALL_ROOT/log"
if [[ ! -e "$INSTALL_ROOT/.env" ]]; then
  install -o "$CLIENT_USER" -g "$CLIENT_GROUP" -m 0640 "$INSTALL_ROOT/.env.example" "$INSTALL_ROOT/.env"
  # The broker only accepts a socket directly inside the configured runtime
  # directory, but .env.example ships the production default. Align the
  # freshly copied .env with the runtime directory this setup actually uses,
  # so a custom DOCKER_WATCHDOG_RUNTIME_DIR does not break broker setup.
  # With the default runtime directory this is a no-op. An existing .env is
  # never rewritten here, so user-chosen socket names and invalid values keep
  # their existing behaviour (broker.sh validates them).
  if grep -Eq '^[[:space:]]*WATCHDOG_BROKER_SOCKET[[:space:]]*=' "$INSTALL_ROOT/.env"; then
    awk -v socket="$BROKER_SOCKET" '
      /^[[:space:]]*WATCHDOG_BROKER_SOCKET[[:space:]]*=/ { print "WATCHDOG_BROKER_SOCKET=" socket; next }
      { print }
    ' "$INSTALL_ROOT/.env" > "$INSTALL_ROOT/.env.tmp" && cp "$INSTALL_ROOT/.env.tmp" "$INSTALL_ROOT/.env" && rm -f "$INSTALL_ROOT/.env.tmp"
  else
    printf 'WATCHDOG_BROKER_SOCKET=%s\n' "$BROKER_SOCKET" >> "$INSTALL_ROOT/.env"
  fi
else
  [[ -f "$INSTALL_ROOT/.env" && ! -L "$INSTALL_ROOT/.env" ]] || fail "Existing .env is not a regular file."
  chown "$CLIENT_USER:$CLIENT_GROUP" "$INSTALL_ROOT/.env"
  chmod 0640 "$INSTALL_ROOT/.env"
fi

# The shared broker installer creates/owns the restricted socket group and authorizes this UID.
[[ -f "$INSTALL_ROOT/bootstrap/broker.sh" && ! -L "$INSTALL_ROOT/bootstrap/broker.sh" ]] || fail "Shared broker setup implementation is missing."
# shellcheck source=bootstrap/broker.sh
source "$INSTALL_ROOT/bootstrap/broker.sh"
info "Installing the restricted host broker for UID $CONTAINER_UID..."
DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_ROOT" DOCKER_WATCHDOG_CLIENT_USER="$CLIENT_USER" DOCKER_WATCHDOG_RUNTIME_DIR="$RUNTIME_DIR" watchdog_install_broker
systemctl is-active --quiet docker-watchdog-broker.service || fail "Restricted broker service did not become active."
[[ -S "$BROKER_SOCKET" ]] || fail "Restricted broker socket was not created."
socket_metadata="$(stat -c '%u:%g:%a' "$BROKER_SOCKET")"
expected_socket_gid="$(getent group "$BROKER_GROUP" | cut -d: -f3)"
[[ "$socket_metadata" == "0:$expected_socket_gid:660" ]] || fail "Broker socket ownership or permissions are unsafe: $socket_metadata"

# broker.sh owns runtime paths with the broker group; retain the container's primary GID.
chown -R "$CLIENT_USER:$BROKER_GROUP" "$INSTALL_ROOT/var" "$INSTALL_ROOT/log"
chmod 0750 "$INSTALL_ROOT/var" "$INSTALL_ROOT/var/states" "$INSTALL_ROOT/var/maintenance" "$INSTALL_ROOT/log"

if [[ ! -e "$INSTALL_ROOT/.container.env" ]]; then
  cat > "$INSTALL_ROOT/.container.env" <<ENV
WATCHDOG_CONTAINER_UID=$CONTAINER_UID
WATCHDOG_CONTAINER_GID=$CONTAINER_GID
WATCHDOG_BROKER_GID=$(getent group "$BROKER_GROUP" | cut -d: -f3)
WATCHDOG_CONFIG_FILE=$INSTALL_ROOT/.env
WATCHDOG_STATE_PATH=$INSTALL_ROOT/var
WATCHDOG_LOG_PATH=$INSTALL_ROOT/log
WATCHDOG_BROKER_SOCKET_HOST=$BROKER_SOCKET
WATCHDOG_CHECK_INTERVAL=60
WATCHDOG_TIMEZONE=Europe/Berlin
WATCHDOG_IMAGE=maralexofficial/docker-watchdog:1.2.1
ENV
  chmod 0600 "$INSTALL_ROOT/.container.env"
else
  [[ -f "$INSTALL_ROOT/.container.env" && ! -L "$INSTALL_ROOT/.container.env" ]] || fail "Existing .container.env is not a regular file."
  info "Preserving existing Compose settings: $INSTALL_ROOT/.container.env"
fi

broker_gid="$(getent group "$BROKER_GROUP" | cut -d: -f3)"
grep -Eq "^WATCHDOG_CONTAINER_UID=$CONTAINER_UID$" "$INSTALL_ROOT/.container.env" || fail "Compose UID does not match the broker-authorized host UID."
grep -Eq "^WATCHDOG_CONTAINER_GID=$CONTAINER_GID$" "$INSTALL_ROOT/.container.env" || fail "Compose GID does not match the host client group."
grep -Eq "^WATCHDOG_BROKER_GID=$broker_gid$" "$INSTALL_ROOT/.container.env" || fail "Compose broker GID does not match the host broker socket group."

info "Validating Compose configuration..."
docker compose --env-file "$INSTALL_ROOT/.container.env" -f "$INSTALL_ROOT/compose.container.yml" config --quiet
info "Building the Watchdog application image..."
docker compose --env-file "$INSTALL_ROOT/.container.env" -f "$INSTALL_ROOT/compose.container.yml" build
info "Starting the Watchdog application container..."
docker compose --env-file "$INSTALL_ROOT/.container.env" -f "$INSTALL_ROOT/compose.container.yml" up -d --no-build
docker compose --env-file "$INSTALL_ROOT/.container.env" -f "$INSTALL_ROOT/compose.container.yml" ps --status running -q | grep -q . || fail "Docker Watchdog container did not remain running. Inspect its Compose logs."

success "Docker Watchdog container setup completed."
printf '\nNext steps:\n'
printf '  Review configuration: sudo nano %s/.env\n' "$INSTALL_ROOT"
printf '  Check container:      sudo docker compose --env-file %s/.container.env -f %s/compose.container.yml ps\n' "$INSTALL_ROOT" "$INSTALL_ROOT"
printf '  View logs:            sudo docker compose --env-file %s/.container.env -f %s/compose.container.yml logs --tail=100\n' "$INSTALL_ROOT" "$INSTALL_ROOT"
printf '\nThe container has access only to the restricted broker socket, never to /var/run/docker.sock.\n'
