#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "\${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

INSTALL_DIR="$TEMP_DIR/opt/docker-watchdog"
BIN_DIR="$TEMP_DIR/usr/local/bin"
SYSTEMD_DIR="$TEMP_DIR/etc/systemd/system"
CRON_FILE="$TEMP_DIR/etc/cron.d/docker-watchdog"
SYSTEMCTL_BIN="$TEMP_DIR/bin/systemctl"
mkdir -p "$TEMP_DIR/bin"
cat > "$SYSTEMCTL_BIN" <<'SYSTEMCTL'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
SYSTEMCTL
chmod 0755 "$SYSTEMCTL_BIN"
export SYSTEMCTL_LOG="$TEMP_DIR/systemctl.log"

run_installer() {
  DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" \
  DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" \
  DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" \
  DOCKER_WATCHDOG_CRON_FILE="$CRON_FILE" \
  DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" \
  DOCKER_WATCHDOG_TEST_SYSTEMD=true \
  DOCKER_WATCHDOG_SCHEDULER=systemd \
    bash "$ROOT/install.sh"
}

run_installer >"$TEMP_DIR/first-install.log"

[[ -x "$INSTALL_DIR/docker-watchdog" ]] || { echo "FAIL: CLI was not installed" >&2; exit 1; }
[[ -x "$INSTALL_DIR/uninstall.sh" ]] || { echo "FAIL: uninstaller was not installed" >&2; exit 1; }
[[ -f "$INSTALL_DIR/.env" ]] || { echo "FAIL: configuration was not created" >&2; exit 1; }
[[ "$(stat -c '%a' "$INSTALL_DIR/.env")" == "600" ]] || { echo "FAIL: configuration permissions are not 0600" >&2; exit 1; }
[[ "$(readlink "$BIN_DIR/docker-watchdog")" == "$INSTALL_DIR/docker-watchdog" ]] || { echo "FAIL: global command symlink is incorrect" >&2; exit 1; }
[[ "$(readlink "$BIN_DIR/docker-watchdog-uninstall")" == "$INSTALL_DIR/uninstall.sh" ]] || { echo "FAIL: uninstaller symlink is incorrect" >&2; exit 1; }
[[ "$("$BIN_DIR/docker-watchdog" version)" == "$(<"$ROOT/VERSION")" ]] || { echo "FAIL: installed CLI version is incorrect" >&2; exit 1; }
[[ -f "$SYSTEMD_DIR/docker-watchdog.service" ]] || { echo "FAIL: systemd service unit was not installed" >&2; exit 1; }
[[ -f "$SYSTEMD_DIR/docker-watchdog.timer" ]] || { echo "FAIL: systemd timer unit was not installed" >&2; exit 1; }
grep -q '^OnCalendar=\*-\*-\* \*:\*:00 || { echo "FAIL: timer interval is incorrect" >&2; exit 1; }
grep -q 'enable --now docker-watchdog.timer' "$SYSTEMCTL_LOG" || { echo "FAIL: systemd timer was not enabled" >&2; exit 1; }

printf 'NTFY_TOKEN=preserve-this-value\n' > "$INSTALL_DIR/.env"
chmod 0600 "$INSTALL_DIR/.env"
run_installer >"$TEMP_DIR/second-install.log"
grep -q '^NTFY_TOKEN=preserve-this-value$' "$INSTALL_DIR/.env" || { echo "FAIL: existing configuration was overwritten" >&2; exit 1; }
grep -q 'Existing configuration preserved' "$TEMP_DIR/second-install.log" || { echo "FAIL: installer did not report configuration preservation" >&2; exit 1; }

printf 'NO\n' | DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" DOCKER_WATCHDOG_CRON_FILE="$CRON_FILE" DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" bash "$ROOT/uninstall.sh" >"$TEMP_DIR/uninstall-cancel.log"
[[ -d "$INSTALL_DIR" && -f "$INSTALL_DIR/.env" ]] || { echo "FAIL: uninstaller removed data without confirmation" >&2; exit 1; }

printf 'REMOVE\n' | DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" DOCKER_WATCHDOG_CRON_FILE="$CRON_FILE" DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" bash "$ROOT/uninstall.sh" >"$TEMP_DIR/uninstall.log"
[[ ! -e "$INSTALL_DIR" ]] || { echo "FAIL: uninstaller left the project directory behind" >&2; exit 1; }
[[ ! -e "$BIN_DIR/docker-watchdog" && ! -e "$BIN_DIR/docker-watchdog-uninstall" ]] || { echo "FAIL: uninstaller left command links behind" >&2; exit 1; }
[[ ! -e "$SYSTEMD_DIR/docker-watchdog.service" && ! -e "$SYSTEMD_DIR/docker-watchdog.timer" ]] || { echo "FAIL: uninstaller left systemd units behind" >&2; exit 1; }
[[ ! -e "$CRON_FILE" ]] || { echo "FAIL: uninstaller left cron schedule behind" >&2; exit 1; }
grep -q 'disable --now docker-watchdog.timer' "$SYSTEMCTL_LOG" || { echo "FAIL: uninstaller did not disable the systemd timer" >&2; exit 1; }

echo "PASS: installer systemd setup, reinstallation, explicit uninstall confirmation and complete cleanup"
 "$SYSTEMD_DIR/docker-watchdog.timer" || { echo "FAIL: timer interval is incorrect" >&2; exit 1; }
grep -q 'enable --now docker-watchdog.timer' "$SYSTEMCTL_LOG" || { echo "FAIL: systemd timer was not enabled" >&2; exit 1; }

printf 'NTFY_TOKEN=preserve-this-value\n' > "$INSTALL_DIR/.env"
chmod 0600 "$INSTALL_DIR/.env"
run_installer >"$TEMP_DIR/second-install.log"
grep -q '^NTFY_TOKEN=preserve-this-value$' "$INSTALL_DIR/.env" || { echo "FAIL: existing configuration was overwritten" >&2; exit 1; }
grep -q 'Existing configuration preserved' "$TEMP_DIR/second-install.log" || { echo "FAIL: installer did not report configuration preservation" >&2; exit 1; }

printf 'NO\n' | DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" DOCKER_WATCHDOG_CRON_FILE="$CRON_FILE" DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" bash "$ROOT/uninstall.sh" >"$TEMP_DIR/uninstall-cancel.log"
[[ -d "$INSTALL_DIR" && -f "$INSTALL_DIR/.env" ]] || { echo "FAIL: uninstaller removed data without confirmation" >&2; exit 1; }

printf 'REMOVE\n' | DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" DOCKER_WATCHDOG_CRON_FILE="$CRON_FILE" DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" bash "$ROOT/uninstall.sh" >"$TEMP_DIR/uninstall.log"
[[ ! -e "$INSTALL_DIR" ]] || { echo "FAIL: uninstaller left the project directory behind" >&2; exit 1; }
[[ ! -e "$BIN_DIR/docker-watchdog" && ! -e "$BIN_DIR/docker-watchdog-uninstall" ]] || { echo "FAIL: uninstaller left command links behind" >&2; exit 1; }
[[ ! -e "$SYSTEMD_DIR/docker-watchdog.service" && ! -e "$SYSTEMD_DIR/docker-watchdog.timer" ]] || { echo "FAIL: uninstaller left systemd units behind" >&2; exit 1; }
[[ ! -e "$CRON_FILE" ]] || { echo "FAIL: uninstaller left cron schedule behind" >&2; exit 1; }
grep -q 'disable --now docker-watchdog.timer' "$SYSTEMCTL_LOG" || { echo "FAIL: uninstaller did not disable the systemd timer" >&2; exit 1; }

echo "PASS: installer systemd setup, reinstallation, explicit uninstall confirmation and complete cleanup"
