#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
source "$ROOT/src/core/logger.sh"
source "$ROOT/bootstrap/config.sh"
watchdog_error() { printf '%s\n' "$*" >&2; }

export WATCHDOG_TIMEZONE=UTC WATCHDOG_LOG_ENABLED=true WATCHDOG_LOG_LEVEL=DEBUG
export WATCHDOG_LOG_FILE="$TEMP_DIR/logs/watchdog.log"
export WATCHDOG_LOG_MAX_SIZE_MB=1 WATCHDOG_LOG_ROTATIONS=2
export MONITORING_LOG_ENABLED=true MONITORING_LOG_FILE="$TEMP_DIR/logs/monitoring.log"
export MONITORING_LOG_MAX_SIZE_MB=1 MONITORING_LOG_ROTATIONS=2

watchdog_log_info "first technical event" >/dev/null
watchdog_monitoring_log INFO "first monitoring event"
[[ -f "$WATCHDOG_LOG_FILE" && -f "$MONITORING_LOG_FILE" ]] || { printf 'FAIL: log files were not created\n' >&2; exit 1; }
[[ "$(stat -c '%a' "$TEMP_DIR/logs")" == 750 ]] || { printf 'FAIL: log directory mode is not 0750\n' >&2; exit 1; }
[[ "$(stat -c '%a' "$WATCHDOG_LOG_FILE")" == 640 && "$(stat -c '%a' "$MONITORING_LOG_FILE")" == 640 ]] || { printf 'FAIL: log file mode is not 0640\n' >&2; exit 1; }

# Force rotation and verify the retention chain.
printf 'old-active-log\n' > "$WATCHDOG_LOG_FILE"
printf 'older-rotation\n' > "$WATCHDOG_LOG_FILE.1"
printf 'oldest-rotation\n' > "$WATCHDOG_LOG_FILE.2"
truncate -s 1048570 "$WATCHDOG_LOG_FILE"
watchdog_log_info "rotation-trigger" >/dev/null
[[ -f "$WATCHDOG_LOG_FILE.1" && -f "$WATCHDOG_LOG_FILE.2" ]] || { printf 'FAIL: rotation files were not retained\n' >&2; exit 1; }
grep -q 'rotation-trigger' "$WATCHDOG_LOG_FILE" || { printf 'FAIL: new message was not written to active log\n' >&2; exit 1; }
[[ "$(stat -c '%a' "$WATCHDOG_LOG_FILE.1")" == 640 ]] || { printf 'FAIL: rotated log permissions are incorrect\n' >&2; exit 1; }
if grep -q 'oldest-rotation' "$WATCHDOG_LOG_FILE.2"; then printf 'FAIL: oldest rotation was not discarded\n' >&2; exit 1; fi

# A symlinked active log must never be followed or modified.
printf 'protected-target\n' > "$TEMP_DIR/protected.log"
rm -f "$WATCHDOG_LOG_FILE"
ln -s "$TEMP_DIR/protected.log" "$WATCHDOG_LOG_FILE"
if watchdog_log_info "must-not-write" >/dev/null 2>&1; then printf 'FAIL: logger accepted a symlinked active log\n' >&2; exit 1; fi
[[ "$(<"$TEMP_DIR/protected.log")" == protected-target ]] || { printf 'FAIL: symlink target was modified\n' >&2; exit 1; }
rm "$WATCHDOG_LOG_FILE"

# A failed append (for example ENOSPC) must be surfaced without recursive logging.
WATCHDOG_LOG_FILE="$TEMP_DIR/failing.log"
watchdog_log_append() {
  printf '[WARN] Cannot write to log file (disk may be full): %s\n' "$1" >&2
  return 1
}
if watchdog_log_info "disk-full simulation" >/dev/null 2>"$TEMP_DIR/write-error"; then
  printf 'FAIL: logger reported success after a failed append\n' >&2
  exit 1
fi
grep -q 'disk may be full' "$TEMP_DIR/write-error" || { printf 'FAIL: failed write was not reported\n' >&2; exit 1; }

if watchdog_log_rotate_file "$TEMP_DIR/invalid.log" 0 5 "line" >/dev/null 2>&1; then
  printf 'FAIL: invalid runtime rotation settings were accepted\n' >&2
  exit 1
fi
export WATCHDOG_ROOT="$TEMP_DIR/config"
mkdir -p "$WATCHDOG_ROOT"
cat > "$WATCHDOG_ROOT/.env" <<'ENV'
WATCHDOG_LOG_MAX_SIZE_MB=0
ENV
if ! watchdog_load_config >/dev/null 2>&1 || watchdog_validate_config >/dev/null 2>&1; then
  printf 'FAIL: invalid log size configuration was accepted\n' >&2
  exit 1
fi
printf 'Log rotation, permissions and write-failure tests passed.\n'
