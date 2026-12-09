#!/usr/bin/env bash
# Shared restricted broker setup implementation.
watchdog_install_broker() {
ROOT="${DOCKER_WATCHDOG_INSTALL_DIR:-/opt/docker-watchdog}"
ENV_FILE="$ROOT/.env"
BROKER="$ROOT/src/integrations/docker/broker.py"
UNIT_DIR="${DOCKER_WATCHDOG_SYSTEMD_DIR:-/etc/systemd/system}"
GROUP="docker-watchdog"
CLIENT_USER="${DOCKER_WATCHDOG_CLIENT_USER:-docker-watchdog}"
RUNTIME_DIR="${DOCKER_WATCHDOG_RUNTIME_DIR:-/run/docker-watchdog}"
SOCKET_PATH="${WATCHDOG_BROKER_SOCKET:-$RUNTIME_DIR/broker.sock}"
MARKER_DIR="${DOCKER_WATCHDOG_BROKER_LIBEXEC_DIR:-/usr/libexec/docker-watchdog}"
MARKER="${DOCKER_WATCHDOG_BROKER_MARKER:-$MARKER_DIR/.docker-watchdog-broker}"
BROKER_DEST="${DOCKER_WATCHDOG_BROKER_PROGRAM:-$MARKER_DIR/broker.py}"
GROUP_CREATED=false
USER_CREATED=false
GROUP_ADDED=false
SYSTEM_ACCOUNT=true
fail() { printf '[FAIL] %s\n' "$*" >&2; exit 1; }
[[ "$(id -u)" -eq 0 ]] || fail "Broker setup must run as root."
[[ -f "$ENV_FILE" && ! -L "$ENV_FILE" ]] || fail "Missing or unsafe configuration: $ENV_FILE"
[[ -f "$BROKER" && ! -L "$BROKER" ]] || fail "Missing or unsafe broker program."
[[ ! -L "$UNIT_DIR" ]] || fail "Refusing a symlinked systemd unit directory."
if [[ -e "$MARKER_DIR" ]]; then
  [[ -d "$MARKER_DIR" && "$(stat -c '%u:%a' "$MARKER_DIR")" == "0:755" ]] || fail "Existing broker directory has unsafe ownership or permissions."
fi
if [[ -e "$MARKER" ]]; then
  [[ -f "$MARKER" && ! -L "$MARKER" && "$(stat -c '%u:%a' "$MARKER")" == "0:600" ]] || fail "Existing broker marker has unsafe ownership or permissions."
fi
if [[ -e "$UNIT_DIR/docker-watchdog-broker.service" ]]; then
  [[ -f "$UNIT_DIR/docker-watchdog-broker.service" && ! -L "$UNIT_DIR/docker-watchdog-broker.service" && -f "$MARKER" ]] || fail "Refusing to overwrite an unowned or unsafe broker service unit."
fi

read_config_value() {
  local key="$1" line value result=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*$ || "$line" =~ ^[[:space:]]*# ]] && continue
    if [[ "$line" =~ ^[[:space:]]*${key}[[:space:]]*=[[:space:]]*(.*)$ ]]; then
      value="${BASH_REMATCH[1]}"
      value="${value%$'\r'}"
      value="${value#\"}"; value="${value%\"}"
      value="${value#\'}"; value="${value%\'}"
      result="$value"
    fi
  done < "$ENV_FILE"
  printf '%s' "$result"
}
SOCKET_PATH="$(read_config_value WATCHDOG_BROKER_SOCKET)"
SOCKET_PATH="${SOCKET_PATH:-$RUNTIME_DIR/broker.sock}"
ENABLE_LABEL="$(read_config_value WATCHDOG_LABEL)"
RESTART_LABEL="$(read_config_value WATCHDOG_RESTART_LABEL)"
ENABLE_LABEL="${ENABLE_LABEL:-watchdog.enable}"
RESTART_LABEL="${RESTART_LABEL:-watchdog.restart}"
label_re='^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$'
[[ "$ENABLE_LABEL" =~ $label_re && "$RESTART_LABEL" =~ $label_re && "$ENABLE_LABEL" != "$RESTART_LABEL" ]] || fail "Invalid or conflicting Docker label configuration."
[[ "$SOCKET_PATH" == "$RUNTIME_DIR/"* && "${SOCKET_PATH#"$RUNTIME_DIR/"}" =~ ^[A-Za-z0-9_.-]+\.sock$ ]] || fail "WATCHDOG_BROKER_SOCKET must be directly inside the configured broker runtime directory."
[[ ! -L "$MARKER_DIR" && ! -L "$MARKER" ]] || fail "Refusing a symlinked broker ownership path."
if [[ -e "$MARKER" ]]; then
  [[ -f "$MARKER" && ! -L "$MARKER" && "$(head -n 1 "$MARKER")" == "docker-watchdog:broker:v1" ]] || fail "Existing broker ownership marker is invalid."
  while IFS='=' read -r key value; do
    case "$key:$value" in
      user_created:true) USER_CREATED=true ;;
      group_created:true) GROUP_CREATED=true ;;
      group_added:true) GROUP_ADDED=true ;;
      client_user:*) CLIENT_USER="${value}" ;;
    esac
  done < "$MARKER"
fi
if [[ "$CLIENT_USER" != "docker-watchdog" ]]; then SYSTEM_ACCOUNT=false; fi
[[ "$CLIENT_USER" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || fail "Invalid broker client account name in ownership marker."
if ! getent group "$GROUP" >/dev/null; then groupadd --system "$GROUP"; GROUP_CREATED=true; fi
if [[ "$SYSTEM_ACCOUNT" == true ]]; then
  if ! id "$CLIENT_USER" >/dev/null 2>&1; then
    useradd --system --gid "$GROUP" --home-dir /nonexistent --shell /usr/sbin/nologin "$CLIENT_USER"; USER_CREATED=true
  fi
else
  id "$CLIENT_USER" >/dev/null 2>&1 || fail "Requested npm client account does not exist: $CLIENT_USER"
fi
if ! id -nG "$CLIENT_USER" | tr ' ' '\n' | grep -Fxq "$GROUP"; then usermod -a -G "$GROUP" "$CLIENT_USER"; GROUP_ADDED=true; fi
CLIENT_UID="$(id -u "$CLIENT_USER")"
SOCKET_GID="$(getent group "$GROUP" | cut -d: -f3)"
[[ "$CLIENT_UID" =~ ^[0-9]+$ && "$SOCKET_GID" =~ ^[0-9]+$ ]] || fail "Could not resolve broker account IDs."

install -d -o root -g root -m 0755 "$MARKER_DIR"
install -o root -g root -m 0755 "$BROKER" "$BROKER_DEST"
printf 'docker-watchdog:broker:v1\nuser_created=%s\ngroup_created=%s\ngroup_added=%s\nclient_user=%s\n' "$USER_CREATED" "$GROUP_CREATED" "$GROUP_ADDED" "$CLIENT_USER" > "$MARKER"
chown root:root "$MARKER"
chmod 0600 "$MARKER"
install -d -o root -g root -m 0755 "$UNIT_DIR"
cat > "$UNIT_DIR/docker-watchdog-broker.service" <<UNIT
[Unit]
Description=Docker Watchdog restricted Docker action broker
Requires=docker.service
After=docker.service

[Service]
Type=simple
User=root
Group=root
# Access Docker through its socket group without granting DAC override capability.
SupplementaryGroups=docker
CapabilityBoundingSet=CAP_CHOWN
AmbientCapabilities=
RuntimeDirectory=$(basename "$RUNTIME_DIR")
RuntimeDirectoryMode=0755
ExecStart=/usr/bin/python3 $BROKER_DEST --client-uid $CLIENT_UID --socket-group $SOCKET_GID --broker-socket $SOCKET_PATH --enable-label $ENABLE_LABEL --restart-label $RESTART_LABEL
Restart=on-failure
RestartSec=2
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectHome=true
ProtectHostname=true
ProtectClock=true
ProtectProc=invisible
ProcSubset=pid
RestrictNamespaces=true
RestrictRealtime=true
ProtectSystem=strict
ReadWritePaths=$RUNTIME_DIR
RestrictAddressFamilies=AF_UNIX
LockPersonality=true
MemoryDenyWriteExecute=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
SystemCallArchitectures=native

[Install]
WantedBy=multi-user.target
UNIT

install -d -o "$CLIENT_USER" -g "$GROUP" -m 0750 "$ROOT/var" "$ROOT/var/states" "$ROOT/var/maintenance" "$ROOT/log"
chown "$CLIENT_USER:$GROUP" "$ROOT/.env"
chmod 0640 "$ROOT/.env"
chown -R "$CLIENT_USER:$GROUP" "$ROOT/var" "$ROOT/log"
chmod 0750 "$ROOT/var" "$ROOT/var/states" "$ROOT/var/maintenance" "$ROOT/log"

systemctl daemon-reload
# Restart, not just enable --now: enable --now does not restart a
# broker that is already running, so a re-install or update would
# otherwise leave the old broker code in memory and the new broker
# code would never take effect.
systemctl enable docker-watchdog-broker.service
systemctl restart docker-watchdog-broker.service
printf '[ OK ] Restricted Docker broker installed and restarted.\n'
printf '[INFO] Watchdog client UID: %s; broker socket group: %s.\n' "$CLIENT_UID" "$SOCKET_GID"
}
