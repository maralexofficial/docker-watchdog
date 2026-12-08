#!/usr/bin/env bash
set -Eeuo pipefail

UNINSTALL_MODE="${DOCKER_WATCHDOG_UNINSTALL_MODE:-system}"
if [[ "$UNINSTALL_MODE" == "docker" ]]; then
  INSTALL_DIR="${DOCKER_WATCHDOG_DOCKER_INSTALL_DIR:-/opt/docker-watchdog-container}"
else
  INSTALL_DIR="${DOCKER_WATCHDOG_INSTALL_DIR:-/opt/docker-watchdog}"
fi
BIN_DIR="${DOCKER_WATCHDOG_BIN_DIR:-/usr/local/bin}"
SYSTEMD_DIR="${DOCKER_WATCHDOG_SYSTEMD_DIR:-/etc/systemd/system}"
CRON_FILE="${DOCKER_WATCHDOG_CRON_FILE:-/etc/cron.d/docker-watchdog}"
SYSTEMCTL_BIN="${DOCKER_WATCHDOG_SYSTEMCTL_BIN:-systemctl}"
CLI_LINK="$BIN_DIR/docker-watchdog"
UNINSTALL_LINK="$BIN_DIR/docker-watchdog-uninstall"
BROKER_MARKER="/usr/libexec/docker-watchdog/.docker-watchdog-broker"
BROKER_MARKER_VALID=false
BROKER_USER_CREATED=false
BROKER_GROUP_CREATED=false
BROKER_GROUP_ADDED=false
BROKER_CLIENT_USER="docker-watchdog"
if [[ ! -L /usr/libexec/docker-watchdog && -d /usr/libexec/docker-watchdog && "$(stat -c '%u:%a' /usr/libexec/docker-watchdog)" == "0:755" && -f "$BROKER_MARKER" && ! -L "$BROKER_MARKER" && "$(stat -c '%u:%a' "$BROKER_MARKER")" == "0:600" && "$(head -n 1 "$BROKER_MARKER")" == "docker-watchdog:broker:v1" ]]; then
  BROKER_MARKER_VALID=true
  while IFS='=' read -r key value; do
    case "$key:$value" in
      user_created:true) BROKER_USER_CREATED=true ;;
      group_created:true) BROKER_GROUP_CREATED=true ;;
      group_added:true) BROKER_GROUP_ADDED=true ;;
      client_user:*) BROKER_CLIENT_USER="$value" ;;
    esac
  done < "$BROKER_MARKER"
fi
info() { printf '[INFO] %s\n' "$*"; }
success() { printf '[ OK ] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
fail() { printf '[FAIL] %s\n' "$*" >&2; exit 1; }

uninstaller_error_trap() {
  local exit_code=$?
  trap - ERR
  fail "Uninstallation stopped after an unexpected command failure (exit code $exit_code). Review the preceding output."
}
uninstaller_signal_trap() {
  local signal="$1" exit_code="$2"
  trap - "$signal"
  warn "Uninstallation aborted by $signal. Remaining files were not intentionally removed beyond completed steps."
  exit "$exit_code"
}
trap uninstaller_error_trap ERR
trap 'uninstaller_signal_trap INT 130' INT
trap 'uninstaller_signal_trap TERM 143' TERM

if [[ "$(uname -s)" != "Linux" ]]; then fail "Docker Watchdog currently supports Linux only."; fi

# Docker deployment uses the same uninstaller entrypoint but has a distinct,
# ownership-marked root. Only its Compose application is stopped and removed.
if [[ "$UNINSTALL_MODE" == "docker" ]]; then
  [[ "$INSTALL_DIR" == "/opt/docker-watchdog-container" || "${DOCKER_WATCHDOG_TEST_INSTALL:-false}" == "true" ]] || fail "Refusing unexpected Docker installation path."
  [[ ! -L "$INSTALL_DIR" && -d "$INSTALL_DIR" ]] || fail "Refusing a missing, non-directory or symlinked Docker installation path."
  INSTALL_REAL="$(cd -- "$INSTALL_DIR" && pwd -P)"
  [[ "$INSTALL_REAL" == "$INSTALL_DIR" ]] || fail "Docker installation path is not canonical."
  docker_marker="$INSTALL_REAL/.docker-watchdog-docker-install"
  marker_owner="0"
  [[ "${DOCKER_WATCHDOG_TEST_INSTALL:-false}" == "true" ]] && marker_owner="$(id -u)"
  [[ -f "$docker_marker" && ! -L "$docker_marker" && "$(stat -c '%u:%a' "$docker_marker")" == "$marker_owner:600" && "$(head -n 1 "$docker_marker")" == "docker-watchdog:docker:v1" ]] || fail "Docker installation ownership marker missing, unsafe or invalid."
  [[ -f "$INSTALL_REAL/compose.container.yml" && ! -L "$INSTALL_REAL/compose.container.yml" ]] || fail "Docker Compose definition missing or unsafe."
  [[ -f "$INSTALL_REAL/.container.env" && ! -L "$INSTALL_REAL/.container.env" ]] || fail "Docker Compose environment file missing or unsafe."
  [[ "$(id -u)" -eq 0 || "${DOCKER_WATCHDOG_TEST_INSTALL:-false}" == "true" ]] || fail "Run the Docker uninstaller as root: sudo docker-watchdog-container-uninstall"
  [[ ! -L "$SYSTEMD_DIR" && ! -L "$BIN_DIR" ]] || fail "Refusing to clean through a symlinked system directory."

  docker_link="${DOCKER_WATCHDOG_DOCKER_UNINSTALL_LINK:-/usr/local/bin/docker-watchdog-container-uninstall}"
  docker_user_created=false
  docker_group_created=false
  while IFS='=' read -r key value; do
    case "$key:$value" in
      client_user_created:true) docker_user_created=true ;;
      client_group_created:true) docker_group_created=true ;;
    esac
  done < "$docker_marker"

  # Only remove the broker if its verified marker assigns it to this Docker
  # installation's dedicated client account. Never touch another install's broker.
  docker_broker_owned=false
  if [[ "$BROKER_MARKER_VALID" == true && "$BROKER_CLIENT_USER" == "docker-watchdog-container" ]]; then
    docker_broker_owned=true
  fi

  printf 'This removes the owned Docker Watchdog application deployment:\n'
  printf '  Installation and local configuration/data: %s\n' "$INSTALL_DIR"
  printf '  Compose application container: docker-watchdog\n'
  printf '  Dedicated client account/group: docker-watchdog-container (only if installer-created)\n'
  if [[ "$docker_broker_owned" == true ]]; then
    printf '  Restricted broker service and its owned resources\n'
  else
    printf '  Restricted broker resources: retained (not owned by this installation)\n'
  fi
  printf '\nCompose is stopped with down --remove-orphans. Named volumes, images and unrelated containers are retained.\n'
  printf 'The installation includes .env credentials, logs and runtime state.\n\n'
  printf 'Type REMOVE to confirm permanent deletion: '
  confirmation=""
  if ! IFS= read -r confirmation; then fail "No confirmation received; nothing was removed."; fi
  [[ "$confirmation" == "REMOVE" ]] || { info "Confirmation did not match. Nothing was removed."; exit 0; }

  docker compose --env-file "$INSTALL_REAL/.container.env" -f "$INSTALL_REAL/compose.container.yml" down --remove-orphans

  if [[ "$docker_broker_owned" == true ]]; then
    "$SYSTEMCTL_BIN" disable --now docker-watchdog-broker.service >/dev/null 2>&1 || true
    rm -f -- "$SYSTEMD_DIR/docker-watchdog-broker.service"
    rm -rf -- /usr/libexec/docker-watchdog
    if [[ "$BROKER_GROUP_ADDED" == true ]] && id "$BROKER_CLIENT_USER" >/dev/null 2>&1; then
      gpasswd -d "$BROKER_CLIENT_USER" docker-watchdog >/dev/null 2>&1 || warn "Could not remove broker group membership."
    fi
    if [[ "$BROKER_GROUP_CREATED" == true ]] && getent group docker-watchdog >/dev/null 2>&1; then
      groupdel docker-watchdog >/dev/null 2>&1 || warn "Could not remove installer-created broker group."
    fi
    "$SYSTEMCTL_BIN" daemon-reload >/dev/null 2>&1 || true
    "$SYSTEMCTL_BIN" reset-failed docker-watchdog-broker.service >/dev/null 2>&1 || true
  fi

  if [[ "$docker_user_created" == true ]] && id docker-watchdog-container >/dev/null 2>&1; then
    userdel docker-watchdog-container >/dev/null 2>&1 || warn "Could not remove installer-created Docker client account."
  fi
  if [[ "$docker_group_created" == true ]] && getent group docker-watchdog-container >/dev/null 2>&1; then
    groupdel docker-watchdog-container >/dev/null 2>&1 || warn "Could not remove installer-created Docker client group."
  fi

  if [[ -L "$docker_link" ]]; then
    resolved="$(readlink -f -- "$docker_link" 2>/dev/null || true)"
    [[ "$resolved" == "$INSTALL_REAL/docker-uninstall.sh" ]] && rm -f -- "$docker_link"
  elif [[ -e "$docker_link" ]]; then
    warn "Kept unrelated command path: $docker_link"
  fi
  rm -rf -- "$INSTALL_REAL"
  success "Docker Watchdog Compose deployment and its owned installation data were removed."
  if [[ "$docker_broker_owned" == true ]]; then
    success "Removed the broker resources assigned to the Docker installation."
  else
    info "Retained broker resources because ownership could not be established."
  fi
  exit 0
fi

# Validate ownership and destructive targets before asking for confirmation.
[[ ! -L "$INSTALL_DIR" && -d "$INSTALL_DIR" ]] || fail "Refusing to remove a missing, non-directory or symlinked installation path: $INSTALL_DIR"
INSTALL_REAL="$(cd -- "$INSTALL_DIR" && pwd -P)"
if [[ "${DOCKER_WATCHDOG_TEST_INSTALL:-false}" != "true" ]]; then
  [[ "$INSTALL_REAL" == "/opt/docker-watchdog" ]] || fail "Refusing non-standard installation path: $INSTALL_REAL"
  [[ "$BIN_DIR" == "/usr/local/bin" && "$SYSTEMD_DIR" == "/etc/systemd/system" && "$CRON_FILE" == "/etc/cron.d/docker-watchdog" ]] || fail "Refusing overridden system cleanup paths outside test mode."
fi
marker="$INSTALL_REAL/.docker-watchdog-install"
[[ -f "$marker" && ! -L "$marker" && "$(head -n 1 "$marker")" == "docker-watchdog:system:v1" ]] || fail "Installation ownership marker missing or invalid; no files were removed."
INSTALL_SOURCE="system"
while IFS='=' read -r key value; do
  [[ "$key" == "source" ]] && INSTALL_SOURCE="$value"
done < "$marker"
[[ "$INSTALL_SOURCE" == "system" || "$INSTALL_SOURCE" == "npm" ]] || fail "Unknown installation source marker; no files were removed."
for cleanup_dir in "$BIN_DIR" "$SYSTEMD_DIR"; do
  [[ ! -L "$cleanup_dir" ]] || fail "Refusing to clean through a symlinked system directory: $cleanup_dir"
done
if [[ "$(id -u)" -ne 0 && ( "$INSTALL_DIR" == "/opt/docker-watchdog" || "$BIN_DIR" == "/usr/local/bin" || "$SYSTEMD_DIR" == "/etc/systemd/system" || "$CRON_FILE" == "/etc/cron.d/docker-watchdog" ) ]]; then
  fail "Run the uninstaller as root: sudo docker-watchdog-uninstall"
fi

printf 'This permanently removes the Docker Watchdog system installation:\n'
printf '  Project and ALL local data: %s\n' "$INSTALL_DIR"
printf '  CLI command:                %s\n' "$CLI_LINK"
printf '  Uninstaller command:        %s\n' "$UNINSTALL_LINK"
printf '  systemd units:              %s/docker-watchdog.{service,timer} and docker-watchdog-broker.service\n' "$SYSTEMD_DIR"
printf '  Cron schedule:              %s\n' "$CRON_FILE"
printf '\nThis includes .env credentials, logs, state, lock files and maintenance markers.\n'
printf 'Docker containers, images, volumes and Docker configuration are NOT modified.\n'
printf '\nType REMOVE to confirm permanent deletion: '
confirmation=""
if ! IFS= read -r confirmation; then fail "No confirmation received; nothing was removed."; fi
[[ "$confirmation" == "REMOVE" ]] || { info "Confirmation did not match. Nothing was removed."; exit 0; }

if [[ -x "$SYSTEMCTL_BIN" || "$(command -v "$SYSTEMCTL_BIN" 2>/dev/null || true)" != "" ]]; then
  "$SYSTEMCTL_BIN" disable --now docker-watchdog.timer >/dev/null 2>&1 || true
  if [[ "$BROKER_MARKER_VALID" == true ]]; then "$SYSTEMCTL_BIN" disable --now docker-watchdog-broker.service >/dev/null 2>&1 || true; fi
  "$SYSTEMCTL_BIN" stop docker-watchdog.service >/dev/null 2>&1 || true
fi

rm -f -- "$SYSTEMD_DIR/docker-watchdog.timer" "$SYSTEMD_DIR/docker-watchdog.service"
if [[ "$BROKER_MARKER_VALID" == true ]]; then
  rm -rf -- /usr/libexec/docker-watchdog
  if [[ "$BROKER_USER_CREATED" == true && "$BROKER_CLIENT_USER" == "docker-watchdog" ]] && id docker-watchdog >/dev/null 2>&1; then
    userdel docker-watchdog >/dev/null 2>&1 || warn "Could not remove installer-created docker-watchdog account."
  elif [[ "$BROKER_GROUP_ADDED" == true ]] && id "$BROKER_CLIENT_USER" >/dev/null 2>&1; then
    gpasswd -d "$BROKER_CLIENT_USER" docker-watchdog >/dev/null 2>&1 || warn "Could not remove installer-added broker group membership."
  fi
  if [[ "$BROKER_GROUP_CREATED" == true ]] && getent group docker-watchdog >/dev/null 2>&1; then
    groupdel docker-watchdog >/dev/null 2>&1 || warn "Could not remove installer-created docker-watchdog group."
  fi
else
  warn "Kept broker files, service unit and accounts because the broker ownership marker is missing or invalid."
fi
if [[ "$BROKER_MARKER_VALID" == true ]]; then
  rm -f -- "$SYSTEMD_DIR/docker-watchdog-broker.service"
  if [[ -x "$SYSTEMCTL_BIN" || "$(command -v "$SYSTEMCTL_BIN" 2>/dev/null || true)" != "" ]]; then
    "$SYSTEMCTL_BIN" daemon-reload >/dev/null 2>&1 || true
    "$SYSTEMCTL_BIN" reset-failed docker-watchdog-broker.service >/dev/null 2>&1 || true
fi
  fi
if [[ "$BROKER_MARKER_VALID" == true ]]; then success "Removed owned systemd timer and broker resources."; else success "Removed watchdog timer; unverified broker resources were retained."; fi

if [[ -f "$CRON_FILE" ]]; then
  rm -f -- "$CRON_FILE"
  success "Removed cron schedule."
fi

for link in "$CLI_LINK" "$UNINSTALL_LINK"; do
  if [[ -L "$link" ]]; then
    resolved="$(readlink -f -- "$link" 2>/dev/null || true)"
    case "$resolved" in
      "$INSTALL_DIR"/*) rm -f -- "$link"; success "Removed command link: $link" ;;
      *) warn "Kept unrelated symlink: $link" ;;
    esac
  elif [[ -e "$link" ]]; then
    warn "Kept unrelated file: $link"
  fi
done

if [[ -d "$INSTALL_DIR" ]]; then
  rm -rf -- "$INSTALL_DIR"
  success "Removed project directory and all configuration/runtime data."
else
  info "Project directory did not exist."
fi

success "Docker Watchdog system installation completely removed."
if [[ "$INSTALL_SOURCE" == "npm" ]]; then
  npm_bin="$(command -v npm 2>/dev/null || true)"
  if [[ -n "$npm_bin" ]]; then
    "$npm_bin" uninstall --global @maralexofficial/docker-watchdog || warn "System runtime was removed, but the global npm package could not be removed."
  else
    warn "System runtime was removed, but npm is unavailable; remove @maralexofficial/docker-watchdog with npm manually."
  fi
fi
