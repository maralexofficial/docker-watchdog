#!/usr/bin/env bash
set -Eeuo pipefail

INSTALL_DIR="${DOCKER_WATCHDOG_INSTALL_DIR:-/opt/docker-watchdog}"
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
