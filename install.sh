#!/usr/bin/env bash
set -Eeuo pipefail

REPOSITORY="https://github.com/maralexofficial/docker-watchdog"
INSTALL_DIR="${DOCKER_WATCHDOG_INSTALL_DIR:-/opt/docker-watchdog}"
BIN_DIR="${DOCKER_WATCHDOG_BIN_DIR:-/usr/local/bin}"
SYSTEMD_DIR="${DOCKER_WATCHDOG_SYSTEMD_DIR:-/etc/systemd/system}"
CRON_FILE="${DOCKER_WATCHDOG_CRON_FILE:-/etc/cron.d/docker-watchdog}"
SYSTEMCTL_BIN="${DOCKER_WATCHDOG_SYSTEMCTL_BIN:-systemctl}"
REF="${DOCKER_WATCHDOG_REF:-main}"
TARGET="$BIN_DIR/docker-watchdog"
UNINSTALL_TARGET="$BIN_DIR/docker-watchdog-uninstall"
INSTALL_SOURCE="${DOCKER_WATCHDOG_INSTALL_SOURCE:-system}"
TEMP_DIR=""
INSTALL_SOURCE="${DOCKER_WATCHDOG_INSTALL_SOURCE:-system}"

info() { printf '[INFO] %s\n' "$*"; }
success() { printf '[ OK ] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
fail() { printf '[FAIL] %s\n' "$*" >&2; exit 1; }

installer_error_trap() {
  local exit_code=$?
  trap - ERR
  fail "Installation stopped after an unexpected command failure (exit code $exit_code). Review the preceding output."
}
installer_signal_trap() {
  local signal="$1" exit_code="$2"
  trap - "$signal"
  warn "Installation aborted by $signal."
  exit "$exit_code"
}
trap installer_error_trap ERR
trap 'installer_signal_trap INT 130' INT
trap 'installer_signal_trap TERM 143' TERM

cleanup() {
  if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then rm -rf -- "$TEMP_DIR"; fi
}
trap cleanup EXIT

if [[ "$(uname -s)" != "Linux" ]]; then fail "Docker Watchdog currently supports Linux only."; fi
if [[ "$(id -u)" -ne 0 && ( "$INSTALL_DIR" == "/opt/docker-watchdog" || "$BIN_DIR" == "/usr/local/bin" || "$SYSTEMD_DIR" == "/etc/systemd/system" || "$CRON_FILE" == "/etc/cron.d/docker-watchdog" ) ]]; then
  fail "Run the system-wide installer as root: curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/install.sh | sudo bash"
fi

for command_name in bash tar install ln readlink; do
  command -v "$command_name" >/dev/null 2>&1 || fail "Required command not found: $command_name"
done

SOURCE_ROOT=""
SCRIPT_PATH="${BASH_SOURCE[0]:-}"
if [[ -n "$SCRIPT_PATH" && -f "$SCRIPT_PATH" ]]; then
  SCRIPT_DIR="$(cd -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)"
  if [[ -x "$SCRIPT_DIR/docker-watchdog" && -f "$SCRIPT_DIR/.env.example" ]]; then SOURCE_ROOT="$SCRIPT_DIR"; fi
fi

if [[ -z "$SOURCE_ROOT" ]]; then
  command -v curl >/dev/null 2>&1 || fail "curl is required for online installation."
  info "Downloading Docker Watchdog from GitHub ($REF)..."
  TEMP_DIR="$(mktemp -d)"
  mkdir -p "$TEMP_DIR/source"
  ARCHIVE="$TEMP_DIR/docker-watchdog.tar.gz"
  [[ "$REF" =~ ^[A-Za-z0-9._/-]+$ && "$REF" != *".."* ]] || fail "Invalid source ref: $REF"
  curl --fail --silent --show-error --location "$REPOSITORY/archive/$REF.tar.gz" -o "$ARCHIVE" || fail "Could not download the repository archive from GitHub."
  tar -xzf "$ARCHIVE" --strip-components=1 -C "$TEMP_DIR/source" || fail "Could not extract the downloaded repository archive."
  SOURCE_ROOT="$TEMP_DIR/source"
fi

[[ -x "$SOURCE_ROOT/docker-watchdog" ]] || fail "The Docker Watchdog CLI is missing or not executable."
[[ -f "$SOURCE_ROOT/.env.example" ]] || fail "The configuration template .env.example is missing."
[[ -f "$SOURCE_ROOT/VERSION" ]] || fail "The VERSION file is missing."
[[ -f "$SOURCE_ROOT/uninstall.sh" ]] || fail "The uninstaller is missing."

if [[ "${DOCKER_WATCHDOG_TEST_INSTALL:-false}" != "true" ]]; then
  [[ "$INSTALL_DIR" == "/opt/docker-watchdog" ]] || fail "Refusing a non-standard installation directory outside test mode: $INSTALL_DIR"
  [[ "$BIN_DIR" == "/usr/local/bin" && "$SYSTEMD_DIR" == "/etc/systemd/system" && "$CRON_FILE" == "/etc/cron.d/docker-watchdog" ]] || fail "Refusing overridden system cleanup paths outside test mode."
fi
[[ "$INSTALL_DIR" == /* && "$INSTALL_DIR" != "/" && "$INSTALL_DIR" != "/opt" && "$INSTALL_DIR" != "/usr" && "$INSTALL_DIR" != "/usr/local" && "$INSTALL_DIR" != "/var" && "$INSTALL_DIR" != "/etc" ]] || fail "Unsafe installation directory path: $INSTALL_DIR"
[[ "${INSTALL_DIR##*/}" == "docker-watchdog" ]] || fail "Installation directory must be named docker-watchdog."
[[ ! -L "$INSTALL_DIR" ]] || fail "Refusing a symlinked installation directory: $INSTALL_DIR"
if [[ -e "$INSTALL_DIR" && ! -d "$INSTALL_DIR" ]]; then fail "Installation path exists but is not a directory: $INSTALL_DIR"; fi
if [[ -d "$INSTALL_DIR" ]]; then
  existing_real="$(cd -- "$INSTALL_DIR" && pwd -P)"
  [[ "$existing_real" == "$INSTALL_DIR" ]] || fail "Installation path contains a symlink or non-canonical component: $INSTALL_DIR"
  if [[ ! -e "$INSTALL_DIR/.docker-watchdog-install" ]]; then
    [[ -f "$INSTALL_DIR/docker-watchdog" && -f "$INSTALL_DIR/uninstall.sh" && -f "$INSTALL_DIR/.env.example" && -f "$INSTALL_DIR/VERSION" ]] || fail "Refusing to adopt a non-Docker-Watchdog directory: $INSTALL_DIR"
  fi
fi

info "Preparing installation directory: $INSTALL_DIR"
install -d -m 0755 "$INSTALL_DIR"
INSTALL_REAL="$(cd -- "$INSTALL_DIR" && pwd -P)"
[[ "$INSTALL_REAL" == "$INSTALL_DIR" ]] || fail "Installation directory resolves through a symlink: $INSTALL_DIR"
SOURCE_REAL="$(cd -- "$SOURCE_ROOT" && pwd -P)"
INSTALL_REAL="$(cd -- "$INSTALL_DIR" && pwd -P)"
if [[ "$SOURCE_REAL" != "$INSTALL_REAL" ]]; then
  tar -C "$SOURCE_ROOT" --exclude=.git --exclude=.env --exclude=var -cf - . | tar -C "$INSTALL_DIR" -xf -
fi

chmod 0755 "$INSTALL_DIR/docker-watchdog" "$INSTALL_DIR/install.sh" "$INSTALL_DIR/uninstall.sh"
marker="$INSTALL_DIR/.docker-watchdog-install"
if [[ -e "$marker" || -L "$marker" ]]; then
  [[ -f "$marker" && ! -L "$marker" && "$(head -n 1 "$marker")" == "docker-watchdog:system:v1" ]] || fail "Installation ownership marker is invalid: $marker"
else
  [[ "$INSTALL_SOURCE" == "system" || "$INSTALL_SOURCE" == "npm" ]] || fail "Invalid installation source."
  printf 'docker-watchdog:system:v1\nsource=%s\n' "$INSTALL_SOURCE" > "$marker"
  chmod 0600 "$marker"
fi

if [[ ! -e "$INSTALL_DIR/.env" ]]; then
  install -m 0600 "$INSTALL_DIR/.env.example" "$INSTALL_DIR/.env"
  success "Created configuration: $INSTALL_DIR/.env"
else
  chmod 0600 "$INSTALL_DIR/.env"
  success "Existing configuration preserved: $INSTALL_DIR/.env"
fi

if [[ "${DOCKER_WATCHDOG_TEST_INSTALL:-false}" != "true" ]]; then
  command -v systemctl >/dev/null 2>&1 || fail "systemd is required to install the restricted Docker broker service."
  [[ -f "$INSTALL_DIR/src/integrations/docker/broker.py" && ! -L "$INSTALL_DIR/src/integrations/docker/broker.py" ]] || fail "Restricted Docker broker program is missing."
  [[ ! -L /usr/libexec/docker-watchdog ]] || fail "Refusing a symlinked broker installation directory."
  broker_group_created=false
  broker_user_created=false
  if ! getent group docker-watchdog >/dev/null; then groupadd --system docker-watchdog; broker_group_created=true; fi
  if ! id docker-watchdog >/dev/null 2>&1; then
    useradd --system --gid docker-watchdog --home-dir /nonexistent --shell /usr/sbin/nologin docker-watchdog
    broker_user_created=true
  fi
  if ! id -nG docker-watchdog | tr ' ' '\\n' | grep -Fxq docker-watchdog; then
    usermod -a -G docker-watchdog docker-watchdog
  fi
  broker_uid="$(id -u docker-watchdog)"
  broker_gid="$(getent group docker-watchdog | cut -d: -f3)"
  [[ "$broker_uid" =~ ^[0-9]+$ && "$broker_gid" =~ ^[0-9]+$ ]] || fail "Could not resolve broker account IDs."
  install -d -o root -g root -m 0755 /usr/libexec/docker-watchdog
  install -o root -g root -m 0755 "$INSTALL_DIR/src/integrations/docker/broker.py" /usr/libexec/docker-watchdog/broker.py
  printf 'docker-watchdog:broker:v1\\nuser_created=%s\\ngroup_created=%s\\ngroup_added=false\\nclient_user=docker-watchdog\\n' "$broker_user_created" "$broker_group_created" > /usr/libexec/docker-watchdog/.docker-watchdog-broker
  chown root:root /usr/libexec/docker-watchdog/.docker-watchdog-broker
  chmod 0600 /usr/libexec/docker-watchdog/.docker-watchdog-broker
  cat > "$SYSTEMD_DIR/docker-watchdog-broker.service" <<UNIT
[Unit]
Description=Docker Watchdog restricted Docker action broker
Requires=docker.service
After=docker.service

[Service]
Type=simple
User=root
Group=root
SupplementaryGroups=docker
CapabilityBoundingSet=CAP_CHOWN
AmbientCapabilities=
RuntimeDirectory=docker-watchdog
RuntimeDirectoryMode=0755
ExecStart=/usr/bin/python3 /usr/libexec/docker-watchdog/broker.py --client-uid $broker_uid --socket-group $broker_gid --broker-socket /run/docker-watchdog/broker.sock --enable-label watchdog.enable --restart-label watchdog.restart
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
ReadWritePaths=/run/docker-watchdog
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
  chown docker-watchdog:docker-watchdog "$INSTALL_DIR/.env"
  chmod 0640 "$INSTALL_DIR/.env"
  install -d -o docker-watchdog -g docker-watchdog -m 0750 "$INSTALL_DIR/var" "$INSTALL_DIR/var/states" "$INSTALL_DIR/var/maintenance" "$INSTALL_DIR/log"
  chown -R docker-watchdog:docker-watchdog "$INSTALL_DIR/var" "$INSTALL_DIR/log"
  chmod 0750 "$INSTALL_DIR/var" "$INSTALL_DIR/var/states" "$INSTALL_DIR/var/maintenance" "$INSTALL_DIR/log"
  "$SYSTEMCTL_BIN" daemon-reload
  "$SYSTEMCTL_BIN" enable --now docker-watchdog-broker.service
fi

install -d -m 0755 "$BIN_DIR"
for command_target in "$TARGET" "$UNINSTALL_TARGET"; do
  command_name="$(basename "$command_target")"
  source_name="$INSTALL_DIR/$([[ "$command_name" == "docker-watchdog" ]] && printf 'docker-watchdog' || printf 'uninstall.sh')"
  if [[ -L "$command_target" ]]; then
    existing="$(readlink -f -- "$command_target" 2>/dev/null || true)"
    if [[ "$existing" == "$source_name" ]]; then
      :
    elif [[ "$INSTALL_SOURCE" == "npm" && ( "$existing" == "$SOURCE_ROOT/bin/docker-watchdog.js" || "$existing" == "$SOURCE_ROOT/bin/docker-watchdog-uninstall.js" ) ]]; then
      rm -f -- "$command_target"
      ln -s -- "$source_name" "$command_target"
    else
      fail "A different command symlink already exists at $command_target."
    fi
  elif [[ -e "$command_target" ]]; then
    fail "Refusing to overwrite an existing file: $command_target"
  else
    ln -s -- "$source_name" "$command_target"
  fi
done

systemctl_available=false
if [[ -x "$SYSTEMCTL_BIN" || "$(command -v "$SYSTEMCTL_BIN" 2>/dev/null || true)" != "" ]]; then systemctl_available=true; fi
systemd_available=false
if [[ "$systemctl_available" == true && ( -d /run/systemd/system || "${DOCKER_WATCHDOG_TEST_SYSTEMD:-false}" == "true" ) ]]; then systemd_available=true; fi
cron_available=false
if command -v crontab >/dev/null 2>&1 || command -v cron >/dev/null 2>&1 || command -v crond >/dev/null 2>&1 || [[ "${DOCKER_WATCHDOG_TEST_CRON:-false}" == "true" ]]; then cron_available=true; fi

scheduler="${DOCKER_WATCHDOG_SCHEDULER:-}"
if [[ -z "$scheduler" ]]; then
  if [[ -r /dev/tty ]]; then
    printf '\nChoose the monitoring schedule:\n'
    if [[ "$systemd_available" == true ]]; then printf '  1) systemd timer (recommended)\n'; fi
    if [[ "$cron_available" == true ]]; then printf '  2) cron\n'; fi
    printf '  3) Do not schedule (manual checks only)\n'
    default_selection=3
    if [[ "$systemd_available" == true ]]; then default_selection=1
    elif [[ "$cron_available" == true ]]; then default_selection=2
    fi
    read -r -p "Selection [$default_selection]: " selection </dev/tty
    selection="${selection:-$default_selection}"
    case "$selection" in
      1) scheduler=systemd ;;
      2) scheduler=cron ;;
      3) scheduler=none ;;
      *) fail "Invalid scheduler selection." ;;
    esac
  else
    if [[ "$systemd_available" == true ]]; then scheduler=systemd
    elif [[ "$cron_available" == true ]]; then scheduler=cron
    else scheduler=none
    fi
  fi
fi

case "$scheduler" in
  systemd)
    [[ "$systemd_available" == true ]] || fail "systemd is not available. Choose cron or none."
    rm -f -- "$CRON_FILE"
    "$SYSTEMCTL_BIN" disable --now docker-watchdog.timer >/dev/null 2>&1 || true
    install -d -m 0755 "$SYSTEMD_DIR"
    cat > "$SYSTEMD_DIR/docker-watchdog.service" <<UNIT
[Unit]
Description=Docker Watchdog container health check
Wants=docker.service
After=docker.service

[Service]
Type=oneshot
User=docker-watchdog
Group=docker-watchdog
WorkingDirectory=$INSTALL_DIR
ExecStart=$TARGET check
UNIT
    cat > "$SYSTEMD_DIR/docker-watchdog.timer" <<'UNIT'
[Unit]
Description=Run Docker Watchdog every minute

[Timer]
OnCalendar=*-*-* *:*:00
AccuracySec=15s
Persistent=true
Unit=docker-watchdog.service

[Install]
WantedBy=timers.target
UNIT
    "$SYSTEMCTL_BIN" daemon-reload
    "$SYSTEMCTL_BIN" enable --now docker-watchdog.timer
    success "systemd timer enabled (one check per minute)."
    ;;
  cron)
    [[ "$cron_available" == true ]] || fail "Cron is not available. Choose systemd or none."
    if [[ "$systemctl_available" == true ]]; then "$SYSTEMCTL_BIN" disable --now docker-watchdog.timer >/dev/null 2>&1 || true; fi
    rm -f -- "$SYSTEMD_DIR/docker-watchdog.timer" "$SYSTEMD_DIR/docker-watchdog.service"
    if [[ "$systemctl_available" == true ]]; then "$SYSTEMCTL_BIN" daemon-reload >/dev/null 2>&1 || true; fi
    install -d -m 0755 "$(dirname "$CRON_FILE")"
    printf 'SHELL=/bin/bash\nPATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\n* * * * * docker-watchdog %s check\n' "$TARGET" > "$CRON_FILE"
    chmod 0644 "$CRON_FILE"
    success "Cron schedule installed (one check per minute)."
    ;;
  none)
    if [[ "$systemctl_available" == true ]]; then "$SYSTEMCTL_BIN" disable --now docker-watchdog.timer >/dev/null 2>&1 || true; fi
    rm -f -- "$SYSTEMD_DIR/docker-watchdog.timer" "$SYSTEMD_DIR/docker-watchdog.service" "$CRON_FILE"
    if [[ "$systemctl_available" == true ]]; then "$SYSTEMCTL_BIN" daemon-reload >/dev/null 2>&1 || true; fi
    success "No automatic schedule configured."
    ;;
  *)
    fail "Unsupported scheduler '$scheduler'. Use systemd, cron or none."
    ;;
esac

success "Installed Docker Watchdog $(<"$INSTALL_DIR/VERSION")."
success "Command: $TARGET"
success "Uninstaller: $UNINSTALL_TARGET"
success "Docker action broker configured; Watchdog runs without Docker socket access."
printf '\nNext steps:\n'
printf '  1. Review configuration: sudo nano %s/.env\n' "$INSTALL_DIR"
printf '  2. Check installation:   sudo docker-watchdog status\n'
printf '  3. Check schedule:       sudo systemctl status docker-watchdog.timer (systemd)\n'
printf '\nTo remove the complete system installation and its data, run:\n'
printf '  sudo docker-watchdog-uninstall\n'
printf 'The uninstaller requires you to type REMOVE before deleting anything.\n'
