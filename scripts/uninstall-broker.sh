#!/usr/bin/env bash
set -Eeuo pipefail

MARKER_DIR="/usr/libexec/docker-watchdog"
MARKER="$MARKER_DIR/.docker-watchdog-broker"
UNIT="/etc/systemd/system/docker-watchdog-broker.service"

fail() { printf '[FAIL] %s\n' "$*" >&2; exit 1; }
[[ "$(id -u)" -eq 0 ]] || fail "Broker removal requires root. Run: sudo docker-watchdog broker-uninstall."
[[ ! -L "$MARKER_DIR" ]] || fail "Broker marker directory is a symlink; refusing cleanup."
[[ -d "$MARKER_DIR" && "$(stat -c '%u:%a' "$MARKER_DIR")" == "0:755" ]] || fail "Broker marker directory is missing or has unsafe ownership or permissions."
[[ -f "$MARKER" && ! -L "$MARKER" && "$(stat -c '%u:%a' "$MARKER")" == "0:600" && "$(head -n 1 "$MARKER")" == "docker-watchdog:broker:v1" ]] || fail "A valid, root-owned broker ownership marker was not found; refusing cleanup."

USER_CREATED=false
GROUP_CREATED=false
GROUP_ADDED=false
CLIENT_USER="docker-watchdog"
while IFS='=' read -r key value; do
  case "$key:$value" in
    user_created:true) USER_CREATED=true ;;
    group_created:true) GROUP_CREATED=true ;;
    group_added:true) GROUP_ADDED=true ;;
    client_user:*) CLIENT_USER="$value" ;;
  esac
done < "$MARKER"
[[ "$CLIENT_USER" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || fail "Invalid broker client account in ownership marker."

printf 'This removes the restricted Docker broker service and its owned account resources.\n'
printf 'Docker containers, images, volumes, daemon configuration and Watchdog project data are not changed.\n'
printf 'Type REMOVE to confirm: '
confirmation=""
IFS= read -r confirmation || fail "No confirmation received."
[[ "$confirmation" == REMOVE ]] || { printf '[INFO] Cancelled; no broker resources were removed.\n'; exit 0; }

systemctl disable --now docker-watchdog-broker.service >/dev/null 2>&1 || true
rm -f -- "$UNIT"
systemctl daemon-reload
systemctl reset-failed docker-watchdog-broker.service >/dev/null 2>&1 || true
rm -rf -- "$MARKER_DIR"

if [[ "$USER_CREATED" == true && "$CLIENT_USER" != "docker-watchdog" ]]; then fail "Ownership marker claims an unexpected installer-created account."; fi
if [[ "$USER_CREATED" == true ]] && id docker-watchdog >/dev/null 2>&1; then
  userdel docker-watchdog || printf '[WARN] Could not remove installer-created docker-watchdog account.\n' >&2
elif [[ "$GROUP_ADDED" == true ]] && id "$CLIENT_USER" >/dev/null 2>&1; then
  gpasswd -d "$CLIENT_USER" docker-watchdog >/dev/null 2>&1 || printf '[WARN] Could not remove installer-added group membership.\n' >&2
fi
if [[ "$GROUP_CREATED" == true ]] && getent group docker-watchdog >/dev/null 2>&1; then
  groupdel docker-watchdog || printf '[WARN] Could not remove installer-created docker-watchdog group.\n' >&2
fi
printf '[ OK ] Restricted Docker broker removed.\n'
