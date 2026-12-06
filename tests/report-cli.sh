#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

source "$ROOT/src/core/logger.sh"
source "$ROOT/src/core/message_templates.sh"
source "$ROOT/src/cli/commands.sh"
source "$ROOT/src/cli/main.sh"

export WATCHDOG_ROOT="$TEMP_DIR/project" WATCHDOG_TIMEZONE=UTC
export WATCHDOG_LOG_ENABLED=false WATCHDOG_LOG_FILE="$TEMP_DIR/watchdog.log"
export MONITORING_LOG_ENABLED=true MONITORING_LOG_FILE="$TEMP_DIR/monitoring.log"
export WATCHDOG_STATE_DIR="$TEMP_DIR/states"
export NTFY_ENABLED=true NTFY_SERVER="https://ntfy.example.test" NTFY_TOPIC="docker-watchdog-test" NTFY_PRIORITY=4 NTFY_TAGS=warning
export SMTP_ENABLED=true SMTP_HOST="smtp.example.test" SMTP_PORT=587 SMTP_TO="ops@example.test" SMTP_FROM="watchdog@example.test"
mkdir -p "$WATCHDOG_ROOT"

NTFY_CALLS=0 SMTP_CALLS=0 NTFY_RESULT=0 SMTP_RESULT=0
watchdog_check_dependencies() { return 0; }
watchdog_ntfy_notify() { ((NTFY_CALLS += 1)); NTFY_ARGS=("$@"); return "$NTFY_RESULT"; }
watchdog_smtp_notify() { ((SMTP_CALLS += 1)); SMTP_ARGS=("$@"); return "$SMTP_RESULT"; }

watchdog_cli report-test > "$TEMP_DIR/default-output"
output="$(<"$TEMP_DIR/default-output")"
[[ "$NTFY_CALLS" -eq 1 && "$SMTP_CALLS" -eq 1 ]] || { printf 'FAIL: report-test must send to every enabled channel\n' >&2; exit 1; }
[[ "$output" == *"SUCCESS: placeholder daily report written"* && "$output" == *"SUCCESS: placeholder daily report sent via ntfy"* && "$output" == *"SUCCESS: placeholder daily report sent via SMTP"* ]] || { printf 'FAIL: report-test did not report all enabled outputs\n' >&2; exit 1; }
grep -Fq 'TEST REPORT — PLACEHOLDER DATA' "$MONITORING_LOG_FILE" || { printf 'FAIL: report-test did not write the placeholder report to monitoring log\n' >&2; exit 1; }
[[ "${NTFY_ARGS[0]}" == "[Docker Watchdog] Daily Docker report" && "${NTFY_ARGS[1]}" == *"web"* && "${NTFY_ARGS[1]}" == *"PLACEHOLDER DATA"* ]] || { printf 'FAIL: ntfy did not receive the placeholder daily report\n' >&2; exit 1; }
[[ "${SMTP_ARGS[0]}" == "[Docker Watchdog] Daily Docker report" && "${SMTP_ARGS[1]}" == *"database"* ]] || { printf 'FAIL: SMTP did not receive the placeholder daily report\n' >&2; exit 1; }
[[ ! -e "$WATCHDOG_STATE_DIR" ]] || { printf 'FAIL: report-test modified persistent report history/state\n' >&2; exit 1; }
printf 'PASS: report-test sends a clearly marked placeholder report to all enabled outputs without changing state\n'

NTFY_CALLS=0 SMTP_CALLS=0
watchdog_cli report-test log > "$TEMP_DIR/log-output"
[[ "$NTFY_CALLS" -eq 0 && "$SMTP_CALLS" -eq 0 && "$(<"$TEMP_DIR/log-output")" == *"SUCCESS: placeholder daily report written"* ]] || { printf 'FAIL: report-test log-only routing\n' >&2; exit 1; }
printf 'PASS: report-test monitoring-log-only routing\n'

NTFY_CALLS=0 SMTP_CALLS=0
watchdog_cli report-test ntfy > "$TEMP_DIR/ntfy-output"
[[ "$NTFY_CALLS" -eq 1 && "$SMTP_CALLS" -eq 0 && "$(<"$TEMP_DIR/ntfy-output")" == *"SUCCESS: placeholder daily report sent via ntfy"* ]] || { printf 'FAIL: report-test ntfy-only routing\n' >&2; exit 1; }
printf 'PASS: report-test ntfy-only routing\n'

NTFY_CALLS=0 SMTP_CALLS=0
watchdog_cli report-test smtp > "$TEMP_DIR/smtp-output"
[[ "$NTFY_CALLS" -eq 0 && "$SMTP_CALLS" -eq 1 && "$(<"$TEMP_DIR/smtp-output")" == *"SUCCESS: placeholder daily report sent via SMTP"* ]] || { printf 'FAIL: report-test SMTP-only routing\n' >&2; exit 1; }
printf 'PASS: report-test SMTP-only routing\n'

MONITORING_LOG_ENABLED=false
if watchdog_cli report-test log >/dev/null 2>&1; then printf 'FAIL: report-test accepted disabled monitoring log\n' >&2; exit 1; fi
MONITORING_LOG_ENABLED=true
NTFY_ENABLED=false
if watchdog_cli report-test ntfy >/dev/null 2>&1; then printf 'FAIL: report-test accepted disabled ntfy\n' >&2; exit 1; fi
NTFY_ENABLED=true
SMTP_ENABLED=false
if watchdog_cli report-test smtp >/dev/null 2>&1; then printf 'FAIL: report-test accepted disabled SMTP\n' >&2; exit 1; fi
SMTP_ENABLED=true
printf 'PASS: report-test rejects explicitly requested disabled channels\n'

MONITORING_LOG_ENABLED=false NTFY_ENABLED=false SMTP_ENABLED=false
if watchdog_cli report-test >/dev/null 2>&1; then printf 'FAIL: report-test succeeded with all outputs disabled\n' >&2; exit 1; fi
printf 'PASS: report-test rejects empty output configuration\n'

MONITORING_LOG_ENABLED=true NTFY_ENABLED=true SMTP_ENABLED=true NTFY_RESULT=22 SMTP_RESULT=0
if watchdog_cli report-test all >/dev/null 2>&1; then printf 'FAIL: report-test ignored a delivery failure\n' >&2; exit 1; fi
printf 'PASS: report-test propagates delivery failures\n'

if watchdog_cli report-test unknown >/dev/null 2>&1; then printf 'FAIL: report-test accepted an unknown channel\n' >&2; exit 1; fi
if watchdog_cli report-test log ntfy >/dev/null 2>&1; then printf 'FAIL: report-test accepted multiple channel arguments\n' >&2; exit 1; fi
printf 'PASS: report-test validates command arguments\n'
