#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
source "$ROOT/bootstrap/config.sh"
watchdog_error(){ printf '%s\n' "$*" >&2; }
export WATCHDOG_ROOT="$TMP/config"; mkdir -p "$WATCHDOG_ROOT"
cat > "$WATCHDOG_ROOT/.env" <<'ENV'
NTFY_ENABLED=false
NTFY_TOKEN="$(touch SHOULD_NOT_EXECUTE)"
ENV
watchdog_load_config || { echo "FAIL: inert command substitution text was rejected" >&2; exit 1; }
[[ "$NTFY_TOKEN" == '$(touch SHOULD_NOT_EXECUTE)' ]] || { echo "FAIL: command substitution text was not retained literally" >&2; exit 1; }
[[ ! -e "$WATCHDOG_ROOT/SHOULD_NOT_EXECUTE" ]]
cat > "$WATCHDOG_ROOT/.env" <<'ENV'
NTFY_ENABLED=false
UNKNOWN_SETTING=plain-data
ENV
watchdog_load_config
printf 'protected-content\n' > "$TMP/protected"
ln -s "$TMP/protected" "$TMP/watchdog.log"
source "$ROOT/src/core/logger.sh"
WATCHDOG_LOG_ENABLED=true WATCHDOG_LOG_LEVEL=DEBUG WATCHDOG_TIMEZONE=UTC WATCHDOG_LOG_FILE="$TMP/watchdog.log"
if watchdog_log_info "must-not-follow-symlink" >/dev/null 2>&1; then echo "FAIL: logger followed symlink" >&2; exit 1; fi
[[ "$(<"$TMP/protected")" == protected-content ]]
echo "PASS: config execution and symlink security regressions"
