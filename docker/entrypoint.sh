#!/usr/bin/env bash
set -Eeuo pipefail

APP_ROOT="${WATCHDOG_ROOT:-/opt/docker-watchdog}"
INTERVAL="${WATCHDOG_CHECK_INTERVAL:-60}"
CHILD_PID=""

fail() {
  printf '[docker-watchdog-runner] [ERROR] %s\n' "$*" >&2
  exit 2
}

[[ "$INTERVAL" =~ ^[0-9]+$ ]] && (( INTERVAL >= 10 && INTERVAL <= 86400 )) \
  || fail "WATCHDOG_CHECK_INTERVAL must be an integer between 10 and 86400 seconds."
[[ -x "$APP_ROOT/docker-watchdog" && -f "$APP_ROOT/.env" ]] \
  || fail "Application entrypoint or read-only .env mount is missing."

if [[ "${WATCHDOG_REQUIRE_PERSISTENT_MOUNTS:-false}" == true ]]; then
  python3 "$APP_ROOT/docker/persistence-check.py" --root "$APP_ROOT" || exit 2
fi

shutdown() {
  local signal="$1"
  trap - TERM INT
  printf '[docker-watchdog-runner] [INFO] Received %s; stopping cleanly.\n' "$signal" >&2
  if [[ -n "$CHILD_PID" ]] && kill -0 "$CHILD_PID" 2>/dev/null; then
    kill -TERM "$CHILD_PID" 2>/dev/null || true
    wait "$CHILD_PID" 2>/dev/null || true
  fi
  exit 0
}
trap 'shutdown SIGTERM' TERM
trap 'shutdown SIGINT' INT

if [[ "${1:-}" == "--once" ]]; then
  shift
  [[ "$#" -eq 0 ]] || fail "Usage: docker-watchdog-entrypoint [--once]"
  exec "$APP_ROOT/docker-watchdog" check
fi
[[ "$#" -eq 0 ]] || fail "Usage: docker-watchdog-entrypoint [--once]"

printf '[docker-watchdog-runner] [INFO] Starting checks every %s seconds.\n' "$INTERVAL" >&2
while :; do
  "$APP_ROOT/docker-watchdog" check &
  CHILD_PID=$!
  if wait "$CHILD_PID"; then
    status=0
  else
    status=$?
  fi
  CHILD_PID=""
  if (( status != 0 )); then
    printf '[docker-watchdog-runner] [WARN] Check exited with status %s; next attempt in %s seconds.\n' "$status" "$INTERVAL" >&2
  fi
  sleep "$INTERVAL" &
  CHILD_PID=$!
  if wait "$CHILD_PID"; then
    CHILD_PID=""
  else
    status=$?
    CHILD_PID=""
    (( status == 0 )) || [[ "$status" -gt 128 ]] || exit "$status"
  fi
done
