#!/usr/bin/env bash
set -Eeuo pipefail

# Update lifecycle tests: update.sh refuses without an installation,
# reports "already up to date", updates with backup/.env preservation
# and an explicit broker restart, refuses downgrades unless explicitly
# allowed, and fails loudly when verification fails. No real Docker
# daemon or systemd is needed: systemctl is mocked and the broker is
# never started for real (DOCKER_WATCHDOG_TEST_UPDATE=true).

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

fail_case() { echo "FAIL: $1" >&2; exit 1; }

SYSTEMCTL_BIN="$TEMP_DIR/bin/systemctl"
mkdir -p "$TEMP_DIR/bin"
cat > "$SYSTEMCTL_BIN" <<'SYSTEMCTL'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
SYSTEMCTL
chmod 0755 "$SYSTEMCTL_BIN"
export SYSTEMCTL_LOG="$TEMP_DIR/systemctl.log"

make_install_env() {
  # $1 = install dir stem (creates fresh INSTALL_DIR/BIN_DIR/SYSTEMD_DIR/CRON_FILE)
  local stem="$1"
  INSTALL_DIR="$TEMP_DIR/$stem/opt/docker-watchdog"
  BIN_DIR="$TEMP_DIR/$stem/usr/local/bin"
  SYSTEMD_DIR="$TEMP_DIR/$stem/etc/systemd/system"
  CRON_FILE="$TEMP_DIR/$stem/etc/cron.d/docker-watchdog"
}

run_installer() {
  DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" \
  DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" \
  DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" \
  DOCKER_WATCHDOG_CRON_FILE="$CRON_FILE" \
  DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" \
  DOCKER_WATCHDOG_TEST_INSTALL=true \
  DOCKER_WATCHDOG_TEST_SYSTEMD=true \
  DOCKER_WATCHDOG_TEST_CRON=true \
  DOCKER_WATCHDOG_ALLOW_REINSTALL="${DOCKER_WATCHDOG_ALLOW_REINSTALL:-false}" \
  DOCKER_WATCHDOG_SCHEDULER=systemd \
    bash "$ROOT/install.sh"
}

run_updater() {
  # Extra env for the update is passed through the caller's environment
  # (DOCKER_WATCHDOG_UPDATE_SOURCE_DIR etc.); $1 is an optional ref arg.
  DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" \
  DOCKER_WATCHDOG_BIN_DIR="$BIN_DIR" \
  DOCKER_WATCHDOG_SYSTEMD_DIR="$SYSTEMD_DIR" \
  DOCKER_WATCHDOG_SYSTEMCTL_BIN="$SYSTEMCTL_BIN" \
  DOCKER_WATCHDOG_TEST_UPDATE=true \
    bash "$ROOT/update.sh" ${1:+$1}
}

# --- 1. No installation: update must refuse and point at install.sh. ---
make_install_env "no-install"
: > "$SYSTEMCTL_LOG"
if run_updater >"$TEMP_DIR/no-install.log" 2>&1; then
  fail_case "update without an installation unexpectedly succeeded"
fi
grep -Fq 'No Docker Watchdog system installation found' "$TEMP_DIR/no-install.log" || fail_case "missing-installation update produced an unexpected error"
grep -Fq 'install.sh' "$TEMP_DIR/no-install.log" || fail_case "missing-installation update did not point at install.sh"
printf 'PASS: update refuses without an installation\n'

# --- 2. Fresh install, then update to a newer source version. ---
make_install_env "main"
run_installer >"$TEMP_DIR/first-install.log"
[[ -f "$INSTALL_DIR/.docker-watchdog-install" ]] || fail_case "test install did not create the ownership marker"
printf 'NTFY_TOKEN=preserve-this-value\n' > "$INSTALL_DIR/.env"
chmod 0600 "$INSTALL_DIR/.env"
# Pretend the installed version is older than the repo version.
printf '1.2.0\n' > "$INSTALL_DIR/VERSION"

# New source: a copy of the repo at a newer version.
SOURCE_NEW="$TEMP_DIR/source-new"
cp -r "$ROOT" "$SOURCE_NEW"
rm -rf "$SOURCE_NEW/.git"
printf '1.2.2\n' > "$SOURCE_NEW/VERSION"
: > "$SYSTEMCTL_LOG"
export DOCKER_WATCHDOG_UPDATE_SOURCE_DIR="$SOURCE_NEW"
run_updater >"$TEMP_DIR/update.log"
grep -Fq 'Updating Docker Watchdog from 1.2.0 to 1.2.2.' "$TEMP_DIR/update.log" || fail_case "update did not report the version transition"
grep -Fq 'Updated Docker Watchdog from 1.2.0 to 1.2.2.' "$TEMP_DIR/update.log" || fail_case "update did not report success"
[[ "$(<"$INSTALL_DIR/VERSION")" == "1.2.2" ]] || fail_case "installed VERSION was not updated"
[[ "$("$BIN_DIR/docker-watchdog" version)" == "1.2.2" ]] || fail_case "installed CLI does not report the new version"
grep -q '^NTFY_TOKEN=preserve-this-value$' "$INSTALL_DIR/.env" || fail_case "update overwrote the existing configuration"
[[ "$(stat -c '%a' "$INSTALL_DIR/.env")" == "600" ]] || fail_case "configuration permissions are not 0600 after update"
grep -q 'restart docker-watchdog-broker.service' "$SYSTEMCTL_LOG" || fail_case "update did not restart the broker"
BACKUP_DIR="$(grep -F 'Backup created: ' "$TEMP_DIR/update.log" | sed 's/.*Backup created: //')"
[[ -n "$BACKUP_DIR" && -f "$BACKUP_DIR/.env" && -f "$BACKUP_DIR/VERSION" && -f "$BACKUP_DIR/files.tar" ]] || fail_case "update did not create a complete backup"
[[ "$(<"$BACKUP_DIR/VERSION")" == "1.2.0" ]] || fail_case "backup does not contain the previous version"
grep -q '^NTFY_TOKEN=preserve-this-value$' "$BACKUP_DIR/.env" || fail_case "backup does not contain the previous configuration"
[[ "$(stat -c '%a' "$BACKUP_DIR/.env")" == "600" ]] || fail_case "backup configuration permissions are not 0600"
grep -Fq 'Update verification passed.' "$TEMP_DIR/update.log" || fail_case "update did not verify itself"
printf 'PASS: update replaces program files, preserves .env, backs up and restarts the broker\n'

# --- 3. Already up to date: clean exit 0, no backup, no broker restart. ---
: > "$SYSTEMCTL_LOG"
BACKUPS_BEFORE="$(find "$INSTALL_DIR/backup" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l)"
run_updater >"$TEMP_DIR/up-to-date.log"
grep -Fq 'Docker Watchdog 1.2.2 is already up to date. Nothing to do.' "$TEMP_DIR/up-to-date.log" || fail_case "up-to-date update did not report itself as up to date"
BACKUPS_AFTER="$(find "$INSTALL_DIR/backup" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l)"
[[ "$BACKUPS_AFTER" == "$BACKUPS_BEFORE" ]] || fail_case "up-to-date update created a backup"
if grep -q 'restart docker-watchdog-broker.service' "$SYSTEMCTL_LOG"; then fail_case "up-to-date update restarted the broker"; fi
printf 'PASS: up-to-date update exits cleanly without backup or broker restart\n'

# --- 4. Downgrade refused by default, allowed explicitly. ---
SOURCE_OLD="$TEMP_DIR/source-old"
cp -r "$ROOT" "$SOURCE_OLD"
rm -rf "$SOURCE_OLD/.git"
printf '1.2.1\n' > "$SOURCE_OLD/VERSION"
export DOCKER_WATCHDOG_UPDATE_SOURCE_DIR="$SOURCE_OLD"
if run_updater >"$TEMP_DIR/downgrade-refused.log" 2>&1; then
  fail_case "downgrade unexpectedly succeeded without --allow-downgrade"
fi
grep -Fq 'Refusing downgrade from 1.2.2 to 1.2.1' "$TEMP_DIR/downgrade-refused.log" || fail_case "downgrade refusal produced an unexpected error"
[[ "$(<"$INSTALL_DIR/VERSION")" == "1.2.2" ]] || fail_case "refused downgrade changed the installed version"
run_updater --allow-downgrade >"$TEMP_DIR/downgrade-allowed.log" 2>&1
grep -Fq 'Downgrading from 1.2.2 to 1.2.1' "$TEMP_DIR/downgrade-allowed.log" || fail_case "explicit downgrade did not report itself"
[[ "$(<"$INSTALL_DIR/VERSION")" == "1.2.1" ]] || fail_case "explicit downgrade did not change the installed version"
printf 'PASS: downgrade refused by default and allowed explicitly\n'

# --- 5. Failed verification is a failed update, with the backup named. ---
make_install_env "verify-fail"
run_installer >"$TEMP_DIR/verify-install.log"
printf '1.2.0\n' > "$INSTALL_DIR/VERSION"
export DOCKER_WATCHDOG_UPDATE_SOURCE_DIR="$SOURCE_NEW"
export DOCKER_WATCHDOG_UPDATE_VERIFY_COMMAND="false"
if run_updater >"$TEMP_DIR/verify-fail.log" 2>&1; then
  fail_case "update with a failing verification unexpectedly succeeded"
fi
grep -Fq 'Update verification failed' "$TEMP_DIR/verify-fail.log" || fail_case "failed verification produced an unexpected error"
grep -Fq 'backup is at' "$TEMP_DIR/verify-fail.log" || fail_case "failed verification did not name the backup"
[[ "$(<"$INSTALL_DIR/VERSION")" == "1.2.2" ]] || fail_case "failed verification unexpectedly rolled back the files"
unset DOCKER_WATCHDOG_UPDATE_VERIFY_COMMAND
printf 'PASS: failed verification fails the update and names the backup\n'

# --- 6. install.sh refuses a reinstall by default; explicit reinstall still works. ---
make_install_env "main"
unset DOCKER_WATCHDOG_UPDATE_SOURCE_DIR
if run_installer >"$TEMP_DIR/reinstall-refused.log" 2>&1; then
  fail_case "install.sh unexpectedly reinstalled over an existing installation"
fi
grep -Fq 'already installed' "$TEMP_DIR/reinstall-refused.log" || fail_case "install.sh reinstall refusal produced an unexpected error"
grep -Fq 'update.sh' "$TEMP_DIR/reinstall-refused.log" || fail_case "install.sh reinstall refusal did not point at update.sh"
printf 'NTFY_TOKEN=preserve-this-value\n' > "$INSTALL_DIR/.env"
chmod 0600 "$INSTALL_DIR/.env"
DOCKER_WATCHDOG_ALLOW_REINSTALL=true run_installer >"$TEMP_DIR/reinstall-allowed.log"
grep -Fq 'Existing configuration preserved' "$TEMP_DIR/reinstall-allowed.log" || fail_case "explicit reinstall did not preserve the configuration"
grep -q '^NTFY_TOKEN=preserve-this-value$' "$INSTALL_DIR/.env" || fail_case "explicit reinstall overwrote the configuration"
printf 'PASS: install.sh refuses silent reinstalls and honours explicit reinstalls\n'

echo "PASS: update lifecycle (refusal, up-to-date, update, downgrade, verification failure, installer guard)"
