#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
export ROOT
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
npm_cli_test_error() {
  local status=$?
  printf 'FAIL: npm CLI test command failed at line %s (exit %s): %s\\n' "$LINENO" "$status" "$BASH_COMMAND" >&2
  for diagnostic_log in "$TEMP_DIR/first-run.log" "$TEMP_DIR/migration-stderr" "$TEMP_DIR/migration-second-run.log" "$TEMP_DIR/version-stderr"; do
    if [[ -s "$diagnostic_log" ]]; then
      printf '%s\\n' "--- $(basename "$diagnostic_log") ---" >&2
      cat "$diagnostic_log" >&2
    fi
  done
  exit "$status"
}
trap npm_cli_test_error ERR
unset WATCHDOG_ROOT WATCHDOG_DATA_DIR || true
PACKAGE_VAR_EXISTED=false
[[ -e "$ROOT/var" ]] && PACKAGE_VAR_EXISTED=true
export DOCKER_WATCHDOG_HOME="$TEMP_DIR/user-data"
help_output="$(node "$ROOT/bin/docker-watchdog.js" help 2>"$TEMP_DIR/first-run.log")"
[[ "$help_output" == *"Usage: docker-watchdog <command>"* ]] || { printf 'FAIL: npm launcher help output\n' >&2; exit 1; }
[[ -f "$DOCKER_WATCHDOG_HOME/.env" && -L "$DOCKER_WATCHDOG_HOME/bootstrap" && -L "$DOCKER_WATCHDOG_HOME/src" && -L "$DOCKER_WATCHDOG_HOME/.env.example" && -L "$DOCKER_WATCHDOG_HOME/VERSION" && -L "$DOCKER_WATCHDOG_HOME/scripts" ]] || { printf 'FAIL: npm launcher did not create first-run configuration\n' >&2; exit 1; }
[[ "$(stat -c '%a' "$DOCKER_WATCHDOG_HOME")" == "700" ]] || { printf 'FAIL: generated data directory permissions are not 0700\n' >&2; exit 1; }
[[ "$(stat -c '%a' "$DOCKER_WATCHDOG_HOME/.env")" == "600" ]] || { printf 'FAIL: generated configuration permissions are not 0600\n' >&2; exit 1; }

# Simulate an existing installation with an older, partial .env file.
cat > "$DOCKER_WATCHDOG_HOME/.env" <<'ENV'
WATCHDOG_LABEL=custom.watchdog.label
WATCHDOG_LOG_FILE=./var/watchdog.log
MONITORING_LOG_FILE=./var/monitoring.log
NTFY_ENABLED=true
NTFY_TOKEN=preserve-this-secret
DOCKER_WATCHDOG_CONFIG_VERSION=0
LEGACY_CUSTOM_SETTING=keep-me
ENV
old_config="$(<"$DOCKER_WATCHDOG_HOME/.env")"
node "$ROOT/bin/docker-watchdog.js" status >"$TEMP_DIR/migration-status" 2>"$TEMP_DIR/migration-stderr"
grep -Fq 'WATCHDOG_LABEL=custom.watchdog.label' "$DOCKER_WATCHDOG_HOME/.env" || { printf 'FAIL: migration overwrote a custom setting\n' >&2; exit 1; }
grep -Fq 'NTFY_TOKEN=preserve-this-secret' "$DOCKER_WATCHDOG_HOME/.env" || { printf 'FAIL: migration overwrote an existing secret\n' >&2; exit 1; }
grep -Fq 'LEGACY_CUSTOM_SETTING=keep-me' "$DOCKER_WATCHDOG_HOME/.env" || { printf 'FAIL: migration removed an unknown legacy setting\n' >&2; exit 1; }
grep -Fq 'MONITORING_LOG_ENABLED=true' "$DOCKER_WATCHDOG_HOME/.env" || { printf 'FAIL: migration did not add missing current settings\n' >&2; exit 1; }
grep -Fq 'DOCKER_WATCHDOG_CONFIG_VERSION=3' "$DOCKER_WATCHDOG_HOME/.env" || { printf 'FAIL: migration did not upgrade the schema marker\n' >&2; exit 1; }
[[ "$(grep -c '^DOCKER_WATCHDOG_CONFIG_VERSION=' "$DOCKER_WATCHDOG_HOME/.env")" -eq 1 ]] || { printf 'FAIL: migration duplicated the schema marker\n' >&2; exit 1; }
[[ "$(stat -c '%a' "$DOCKER_WATCHDOG_HOME/.env")" == "600" ]] || { printf 'FAIL: migrated configuration permissions are not 0600\n' >&2; exit 1; }
backup_files=("$DOCKER_WATCHDOG_HOME"/.env.backup-*)
[[ "${#backup_files[@]}" -eq 1 ]] || { printf 'FAIL: migration did not create exactly one backup\n' >&2; exit 1; }
[[ "$(<"${backup_files[0]}")" == "$old_config" ]] || { printf 'FAIL: migration backup does not match the original configuration\n' >&2; exit 1; }
[[ "$(stat -c '%a' "${backup_files[0]}")" == "600" ]] || { printf 'FAIL: migration backup permissions are not 0600\n' >&2; exit 1; }
backup_count_before="${#backup_files[@]}"
node "$ROOT/bin/docker-watchdog.js" status >/dev/null 2>"$TEMP_DIR/migration-second-run.log"
backup_files=("$DOCKER_WATCHDOG_HOME"/.env.backup-*)
[[ "${#backup_files[@]}" -eq "$backup_count_before" ]] || { printf 'FAIL: idempotent migration created an unnecessary backup\n' >&2; exit 1; }
printf 'PASS: npm configuration migration preserves values, backs up securely and is idempotent\n'
(
  export WATCHDOG_ROOT="$DOCKER_WATCHDOG_HOME" WATCHDOG_DATA_DIR="$DOCKER_WATCHDOG_HOME"
  source "$ROOT/bootstrap/config.sh"
  watchdog_load_config; watchdog_validate_config
  [[ "$WATCHDOG_STATE_DIR" == "$DOCKER_WATCHDOG_HOME/./var/states" ]] || { printf 'FAIL: migrated npm state path: %s\n' "$WATCHDOG_STATE_DIR" >&2; exit 1; }
  [[ "$WATCHDOG_LOG_FILE" == "$DOCKER_WATCHDOG_HOME/log/watchdog.log" ]] || { printf 'FAIL: npm application log path: %s\n' "$WATCHDOG_LOG_FILE" >&2; exit 1; }
  [[ "$MONITORING_LOG_FILE" == "$DOCKER_WATCHDOG_HOME/log/monitoring.log" ]] || { printf 'FAIL: npm monitoring log path: %s\n' "$MONITORING_LOG_FILE" >&2; exit 1; }
  [[ "$WATCHDOG_LOCK_FILE" == "$DOCKER_WATCHDOG_HOME/./var/watchdog.lock" ]] || { printf 'FAIL: migrated npm lock path: %s\n' "$WATCHDOG_LOCK_FILE" >&2; exit 1; }
  [[ "$WATCHDOG_MAINTENANCE_DIR" == "$DOCKER_WATCHDOG_HOME/./var/maintenance" ]] || { printf 'FAIL: migrated npm maintenance path: %s\n' "$WATCHDOG_MAINTENANCE_DIR" >&2; exit 1; }
  [[ "$NTFY_ENABLED" == true && "$SMTP_ENABLED" == false ]] || { printf 'FAIL: migrated npm notification values: NTFY=%s SMTP=%s\n' "$NTFY_ENABLED" "$SMTP_ENABLED" >&2; exit 1; }
  source "$ROOT/src/core/logger.sh"
  watchdog_log INFO "npm project-local application log test"
  watchdog_monitoring_log INFO "npm project-local monitoring log test"
  [[ -f "$WATCHDOG_DATA_DIR/log/watchdog.log" ]] || { printf 'FAIL: application log was not created in project-local log directory\n' >&2; exit 1; }
  [[ -f "$WATCHDOG_DATA_DIR/log/monitoring.log" ]] || { printf 'FAIL: monitoring log was not created in project-local log directory\n' >&2; exit 1; }
  [[ ! -e "$WATCHDOG_DATA_DIR/var/watchdog.log" && ! -e "$WATCHDOG_DATA_DIR/var/monitoring.log" ]] || { printf 'FAIL: log files were created in the runtime var directory\n' >&2; exit 1; }
)
if grep -q 'untouched template' "$ROOT/bin/docker-watchdog.js"; then
  printf 'FAIL: npm launcher still blocks untouched default configuration\n' >&2
  exit 1
fi
version_output="$(node "$ROOT/bin/docker-watchdog.js" version 2>"$TEMP_DIR/version-stderr")"
expected_version="$(<"$ROOT/VERSION")"
[[ "$version_output" == "$expected_version" ]] || { printf 'FAIL: npm launcher version does not match VERSION\n' >&2; exit 1; }
if [[ "$PACKAGE_VAR_EXISTED" == false && -e "$ROOT/var" ]]; then printf 'FAIL: npm launcher wrote runtime data into the package directory\n' >&2; exit 1; fi
printf 'PASS: npm launcher accepts valid untouched defaults and preserves isolated data paths\n'

# A global npm command must delegate to the canonical system installation
# instead of creating a second npm-managed project tree.
SYSTEM_HOME="$TEMP_DIR/system-install"
mkdir -p "$SYSTEM_HOME"
printf 'docker-watchdog:system:v1\n' > "$SYSTEM_HOME/.docker-watchdog-install"
cat > "$SYSTEM_HOME/docker-watchdog" <<'ENTRYPOINT'
#!/usr/bin/env bash
[[ "$WATCHDOG_DATA_DIR" == "$DOCKER_WATCHDOG_HOME" ]] || exit 91
printf 'SYSTEM_INSTALL_DELEGATION_OK\\n'
ENTRYPOINT
chmod 0755 "$SYSTEM_HOME/docker-watchdog"
delegation_output="$(DOCKER_WATCHDOG_HOME="$SYSTEM_HOME" node "$ROOT/bin/docker-watchdog.js" status)"
[[ "$delegation_output" == *"SYSTEM_INSTALL_DELEGATION_OK"* ]] || { printf 'FAIL: npm launcher did not delegate to the canonical system installation\\n' >&2; exit 1; }
[[ ! -e "$SYSTEM_HOME/.docker-watchdog-npm" ]] || { printf 'FAIL: npm launcher created a competing ownership marker\\n' >&2; exit 1; }
printf 'PASS: npm launcher delegates to the canonical system installation without creating a second runtime\\n'
# This command is expected to fail for an unprivileged npm invocation.
# Disable the inherited ERR trap as well as errexit while capturing that status.
trap - ERR
set +e
broker_install_output="$(node "$ROOT/bin/docker-watchdog.js" broker-install 2>&1)"
broker_install_status=$?
set -e
trap npm_cli_test_error ERR
if [[ "$broker_install_status" -eq 0 || "$broker_install_output" != *"Unknown command: broker-install"* ]]; then
  printf 'FAIL: removed broker-install command must be rejected by the CLI\n' >&2
  exit 1
fi
printf 'PASS: standalone broker-install command is not exposed by the CLI\n'

UNINSTALL_HOME="$TEMP_DIR/npm-uninstall-data"
mkdir -p "$UNINSTALL_HOME/var"
printf 'docker-watchdog:npm:v1\n' > "$UNINSTALL_HOME/.docker-watchdog-npm"
printf 'NTFY_TOKEN=keep-until-confirmed\n' > "$UNINSTALL_HOME/.env"
cat > "$TEMP_DIR/mock-npm" <<'NPM'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$MOCK_NPM_LOG"
NPM
chmod 0755 "$TEMP_DIR/mock-npm"
export MOCK_NPM_LOG="$TEMP_DIR/npm-uninstall.log"
printf 'NO\n' | DOCKER_WATCHDOG_HOME="$UNINSTALL_HOME" script -q -e -c 'node "$ROOT/bin/docker-watchdog-uninstall.js"' /dev/null >"$TEMP_DIR/npm-uninstall-cancel.log"
[[ -f "$UNINSTALL_HOME/.env" ]] || { printf 'FAIL: npm uninstaller deleted data without confirmation\n' >&2; exit 1; }
printf 'REMOVE\n' | DOCKER_WATCHDOG_HOME="$UNINSTALL_HOME" DOCKER_WATCHDOG_NPM_BIN="$TEMP_DIR/mock-npm" script -q -e -c 'node "$ROOT/bin/docker-watchdog-uninstall.js"' /dev/null >"$TEMP_DIR/npm-uninstall-confirm.log"
[[ ! -e "$UNINSTALL_HOME" ]] || { printf 'FAIL: npm uninstaller left project data behind\n' >&2; exit 1; }
grep -Fq 'uninstall --global @maralexofficial/docker-watchdog' "$MOCK_NPM_LOG" || { printf 'FAIL: npm uninstaller did not remove the global package\n' >&2; exit 1; }
printf 'PASS: npm uninstaller confirmation, global package removal and project data cleanup\n'

# Existing custom project-root permissions must not be changed by the npm launcher.
PRESERVE_HOME="$TEMP_DIR/preserve-permissions"
mkdir -p "$PRESERVE_HOME"
chmod 0750 "$PRESERVE_HOME"
printf 'NTFY_ENABLED=false\n' > "$PRESERVE_HOME/.env"
DOCKER_WATCHDOG_HOME="$PRESERVE_HOME" node "$ROOT/bin/docker-watchdog.js" version >/dev/null 2>"$TEMP_DIR/preserve-permissions.log"
[[ "$(stat -c '%a' "$PRESERVE_HOME")" == "750" ]] || { printf 'FAIL: npm launcher changed permissions on an existing data directory\n' >&2; exit 1; }
printf 'PASS: npm launcher preserves existing project-root permissions\n'

# An arbitrary directory without the npm ownership marker must never be deleted.
UNMANAGED_HOME="$TEMP_DIR/unmanaged-data"
mkdir -p "$UNMANAGED_HOME"
printf 'keep-this-file\n' > "$UNMANAGED_HOME/important.txt"
if printf 'REMOVE\n' | DOCKER_WATCHDOG_HOME="$UNMANAGED_HOME" script -q -e -c 'node "$ROOT/bin/docker-watchdog-uninstall.js"' /dev/null >"$TEMP_DIR/npm-uninstall-unmanaged.log" 2>&1; then
  printf 'FAIL: npm uninstaller accepted an unmanaged directory\n' >&2; exit 1
fi
[[ -f "$UNMANAGED_HOME/important.txt" ]] || { printf 'FAIL: npm uninstaller removed unmanaged user data\n' >&2; exit 1; }
printf 'PASS: npm uninstaller refuses unmanaged project roots\n'
