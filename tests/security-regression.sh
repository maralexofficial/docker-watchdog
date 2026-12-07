#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
source "$ROOT/bootstrap/config.sh"
watchdog_error(){ printf '%s\n' "$*" >&2; }
export WATCHDOG_ROOT="$TMP/config"; mkdir -p "$WATCHDOG_ROOT"
printf 'NTFY_ENABLED=false\nNTFY_TOKEN="$(touch %s/SHOULD_NOT_EXECUTE)"\n' "$TMP" > "$WATCHDOG_ROOT/.env"
watchdog_load_config || { echo "FAIL: inert command substitution text was rejected" >&2; exit 1; }
expected_token="$(printf '$(touch %s/SHOULD_NOT_EXECUTE)' "$TMP")"
[[ "$NTFY_TOKEN" == "$expected_token" ]] || { echo "FAIL: command substitution text was not retained literally" >&2; exit 1; }
[[ ! -e "$TMP/SHOULD_NOT_EXECUTE" ]]
if grep -R -nE --exclude-dir=__pycache__ --exclude='*.pyc' --exclude=broker.py '/var/run/docker.sock|docker (ps|inspect|restart)' "$ROOT/src"; then
  echo "FAIL: watchdog runtime contains direct Docker socket or CLI access outside the broker" >&2
  exit 1
fi

cat > "$WATCHDOG_ROOT/.env" <<'ENV'
NTFY_ENABLED=false
UNKNOWN_SETTING=plain-data
ENV
watchdog_load_config
WATCHDOG_BROKER_SOCKET=/tmp/untrusted.sock
if watchdog_validate_config >/dev/null 2>&1; then echo "FAIL: broker socket outside protected runtime directory was accepted" >&2; exit 1; fi
WATCHDOG_BROKER_SOCKET=/run/docker-watchdog/broker.sock
watchdog_validate_config || { echo "FAIL: valid broker socket path was rejected" >&2; exit 1; }
printf 'protected-content\n' > "$TMP/protected"
ln -s "$TMP/protected" "$TMP/watchdog.log"
source "$ROOT/src/core/logger.sh"
WATCHDOG_LOG_ENABLED=true WATCHDOG_LOG_LEVEL=DEBUG WATCHDOG_TIMEZONE=UTC WATCHDOG_LOG_FILE="$TMP/watchdog.log"
if watchdog_log_info "must-not-follow-symlink" >/dev/null 2>&1; then echo "FAIL: logger followed symlink" >&2; exit 1; fi
[[ "$(<"$TMP/protected")" == protected-content ]]
# The privileged broker must remain a narrowly scoped Unix-socket service.
grep -Fq 'SupplementaryGroups=docker' "$ROOT/scripts/install-broker.sh" || {
  echo "FAIL: broker Docker socket group access is missing" >&2; exit 1;
}
grep -Fq 'CapabilityBoundingSet=CAP_CHOWN' "$ROOT/scripts/install-broker.sh" || {
  echo "FAIL: broker capability bounding set is missing" >&2; exit 1;
}
if grep -Fq 'CAP_DAC_OVERRIDE' "$ROOT/scripts/install-broker.sh"; then
  echo "FAIL: broker requests unnecessary DAC override capability" >&2; exit 1
fi
grep -Fq 'RestrictAddressFamilies=AF_UNIX' "$ROOT/scripts/install-broker.sh" || {
  echo "FAIL: broker network address families are not restricted" >&2; exit 1;
}
grep -Fq 'ProtectSystem=strict' "$ROOT/scripts/install-broker.sh" || {
  echo "FAIL: broker filesystem protection is missing" >&2; exit 1;
}
grep -Fq 'ProtectProc=invisible' "$ROOT/scripts/install-broker.sh" || {
  echo "FAIL: broker process visibility restriction is missing" >&2; exit 1;
}
echo "PASS: config, filesystem and broker service security regressions"
