#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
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
  local selected_scheduler="${1:-systemd}"
  DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" \
  DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" \
  DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" \
  DOCKER_WATCHDOG_CRON_FILE="$CRON_FILE" \
  DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" \
  DOCKER_WATCHDOG_TEST_INSTALL=true \
  DOCKER_WATCHDOG_TEST_SYSTEMD=true \
  DOCKER_WATCHDOG_TEST_CRON=true \
  DOCKER_WATCHDOG_ALLOW_REINSTALL="${DOCKER_WATCHDOG_ALLOW_REINSTALL:-false}" \
  DOCKER_WATCHDOG_SCHEDULER="$selected_scheduler" \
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
grep -Fq 'OnCalendar=*-*-* *:*:00' "$SYSTEMD_DIR/docker-watchdog.timer" || { echo "FAIL: timer interval is incorrect" >&2; exit 1; }
grep -q 'enable --now docker-watchdog.timer' "$SYSTEMCTL_LOG" || { echo "FAIL: systemd timer was not enabled" >&2; exit 1; }

printf 'NTFY_TOKEN=preserve-this-value\n' > "$INSTALL_DIR/.env"
chmod 0600 "$INSTALL_DIR/.env"
# Re-running install.sh over an existing installation is refused by
# default and must point at update.sh; an explicit reinstall still works.
if run_installer >"$TEMP_DIR/second-install-refused.log" 2>&1; then
  echo "FAIL: installer reinstalled over an existing installation" >&2
  exit 1
fi
grep -q 'already installed' "$TEMP_DIR/second-install-refused.log" || { echo "FAIL: installer did not report the existing installation" >&2; exit 1; }
grep -q 'update.sh' "$TEMP_DIR/second-install-refused.log" || { echo "FAIL: installer did not point at update.sh" >&2; exit 1; }
DOCKER_WATCHDOG_ALLOW_REINSTALL=true run_installer >"$TEMP_DIR/second-install.log"
grep -q '^NTFY_TOKEN=preserve-this-value$' "$INSTALL_DIR/.env" || { echo "FAIL: existing configuration was overwritten" >&2; exit 1; }
grep -q 'Existing configuration preserved' "$TEMP_DIR/second-install.log" || { echo "FAIL: installer did not report configuration preservation" >&2; exit 1; }

# Invalid scheduler values must fail without damaging the existing installation.
if DOCKER_WATCHDOG_TEST_INSTALL=true DOCKER_WATCHDOG_ALLOW_REINSTALL=true DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" DOCKER_WATCHDOG_CRON_FILE="$CRON_FILE" DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" DOCKER_WATCHDOG_SCHEDULER=invalid bash "$ROOT/install.sh" >"$TEMP_DIR/invalid-scheduler.log" 2>&1; then
  echo "FAIL: installer accepted an unsupported scheduler" >&2
  exit 1
fi
grep -q "Unsupported scheduler" "$TEMP_DIR/invalid-scheduler.log" || { echo "FAIL: invalid scheduler returned an unexpected error" >&2; exit 1; }
[[ -f "$INSTALL_DIR/.env" && -L "$BIN_DIR/docker-watchdog" ]] || { echo "FAIL: invalid scheduler damaged the existing installation" >&2; exit 1; }

DOCKER_WATCHDOG_ALLOW_REINSTALL=true run_installer cron >"$TEMP_DIR/cron-install.log"
[[ -f "$CRON_FILE" ]] || { echo "FAIL: cron schedule was not installed" >&2; exit 1; }
grep -q '\* \* \* \* \* docker-watchdog .*/docker-watchdog check' "$CRON_FILE" || { echo "FAIL: cron schedule entry is incorrect" >&2; exit 1; }
[[ ! -e "$SYSTEMD_DIR/docker-watchdog.timer" && ! -e "$SYSTEMD_DIR/docker-watchdog.service" ]] || { echo "FAIL: switching to cron left systemd units behind" >&2; exit 1; }

SYMLINK_INSTALL_DIR="$TEMP_DIR/opt/docker-watchdog-link"
ln -s "$INSTALL_DIR" "$SYMLINK_INSTALL_DIR"
if DOCKER_WATCHDOG_TEST_INSTALL=true DOCKER_WATCHDOG_INSTALL_DIR="$SYMLINK_INSTALL_DIR" DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" DOCKER_WATCHDOG_CRON_FILE="$CRON_FILE" bash "$ROOT/uninstall.sh" >"$TEMP_DIR/uninstall-symlink.log" 2>&1; then
  echo "FAIL: uninstaller accepted a symlinked installation path" >&2
  exit 1
fi
[[ -f "$INSTALL_DIR/.env" ]] || { echo "FAIL: symlink rejection affected the real installation" >&2; exit 1; }

# npm-origin installations must retain their source marker for uninstall cleanup.
NPM_INSTALL_DIR="$TEMP_DIR/npm-root/docker-watchdog"
DOCKER_WATCHDOG_INSTALL_DIR="$NPM_INSTALL_DIR" DOCKER_WATCHDOG_BIN_DIR="$TEMP_DIR/npm-bin" DOCKER_WATCHDOG_SYSTEMD_DIR="$TEMP_DIR/npm-systemd" DOCKER_WATCHDOG_CRON_FILE="$TEMP_DIR/npm-cron/docker-watchdog" DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" DOCKER_WATCHDOG_TEST_INSTALL=true DOCKER_WATCHDOG_TEST_SYSTEMD=true DOCKER_WATCHDOG_SCHEDULER=systemd DOCKER_WATCHDOG_INSTALL_SOURCE=npm bash "$ROOT/install.sh" >"$TEMP_DIR/npm-install.log"
grep -Fxq 'source=npm' "$NPM_INSTALL_DIR/.docker-watchdog-install" || { echo "FAIL: npm installation source was not recorded" >&2; exit 1; }

printf 'NO\n' | DOCKER_WATCHDOG_TEST_INSTALL=true DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" DOCKER_WATCHDOG_CRON_FILE="$CRON_FILE" DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" bash "$ROOT/uninstall.sh" >"$TEMP_DIR/uninstall-cancel.log"
[[ -d "$INSTALL_DIR" && -f "$INSTALL_DIR/.env" ]] || { echo "FAIL: uninstaller removed data without confirmation" >&2; exit 1; }

printf 'REMOVE\n' | DOCKER_WATCHDOG_TEST_INSTALL=true DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" DOCKER_WATCHDOG_CRON_FILE="$CRON_FILE" DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" bash "$ROOT/uninstall.sh" >"$TEMP_DIR/uninstall.log"
[[ ! -e "$INSTALL_DIR" ]] || { echo "FAIL: uninstaller left the project directory behind" >&2; exit 1; }
[[ ! -e "$BIN_DIR/docker-watchdog" && ! -e "$BIN_DIR/docker-watchdog-uninstall" ]] || { echo "FAIL: uninstaller left command links behind" >&2; exit 1; }
[[ ! -e "$SYSTEMD_DIR/docker-watchdog.service" && ! -e "$SYSTEMD_DIR/docker-watchdog.timer" ]] || { echo "FAIL: uninstaller left systemd units behind" >&2; exit 1; }
[[ ! -e "$CRON_FILE" ]] || { echo "FAIL: uninstaller left cron schedule behind" >&2; exit 1; }
grep -q 'disable --now docker-watchdog.timer' "$SYSTEMCTL_LOG" || { echo "FAIL: uninstaller did not disable the systemd timer" >&2; exit 1; }

# npm-origin uninstall must remove the canonical runtime and invoke global npm cleanup.
NPM_MOCK_DIR="$TEMP_DIR/npm-mock-bin"
mkdir -p "$NPM_MOCK_DIR"
NPM_BIN="$NPM_MOCK_DIR/npm"
cat > "$NPM_BIN" <<'NPM'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$NPM_UNINSTALL_LOG"
NPM
chmod 0755 "$NPM_BIN"
export NPM_UNINSTALL_LOG="$TEMP_DIR/npm-uninstall.log"
printf 'REMOVE\n' | PATH="$NPM_MOCK_DIR:$PATH" DOCKER_WATCHDOG_TEST_INSTALL=true DOCKER_WATCHDOG_INSTALL_DIR="$NPM_INSTALL_DIR" DOCKER_WATCHDOG_BIN_DIR="$TEMP_DIR/npm-bin" DOCKER_WATCHDOG_SYSTEMD_DIR="$TEMP_DIR/npm-systemd" DOCKER_WATCHDOG_CRON_FILE="$TEMP_DIR/npm-cron/docker-watchdog" DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" bash "$ROOT/uninstall.sh" >"$TEMP_DIR/npm-uninstall-output.log"
[[ ! -e "$NPM_INSTALL_DIR" ]] || { echo "FAIL: npm-origin runtime was not removed" >&2; exit 1; }
grep -Fq 'uninstall --global @maralexofficial/docker-watchdog' "$NPM_UNINSTALL_LOG" || { echo "FAIL: npm-origin uninstall did not remove the global npm package" >&2; exit 1; }

echo "PASS: system installer failure/reinstall/scheduler switching and system/npm uninstall lifecycle"
