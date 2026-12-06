#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
source "$ROOT/src/core/logger.sh"
source "$ROOT/src/core/errors.sh"
source "$ROOT/src/core/state.sh"
source "$ROOT/src/core/reports.sh"
export WATCHDOG_TIMEZONE=UTC WATCHDOG_LOG_FILE="$TEMP_DIR/watchdog.log" WATCHDOG_STATE_DIR="$TEMP_DIR/states"
export NTFY_ENABLED=true SMTP_ENABLED=false MONITORING_LOG_ENABLED=false WATCHDOG_DAILY_REPORT_TIME=20:00
if watchdog_report_is_due 2026-12-05 1959; then printf 'FAIL: report was due before configured time\n' >&2; exit 1; fi
if ! watchdog_report_is_due 2026-12-05 2000; then printf 'FAIL: report was not due at configured time\n' >&2; exit 1; fi
watchdog_report_mark_sent 2026-12-05
if watchdog_report_is_due 2026-12-05 2215; then printf 'FAIL: report was due more than once on the same day\n' >&2; exit 1; fi
if ! watchdog_report_is_due 2026-12-06 2000; then printf 'FAIL: report was not due on the following day\n' >&2; exit 1; fi
watchdog_report_mark_sent 2026-12-06
NTFY_ENABLED=false
if watchdog_report_is_due 2026-12-07 2200; then printf 'FAIL: report was due while all event outputs were disabled\n' >&2; exit 1; fi
SMTP_ENABLED=true
if ! watchdog_report_is_due 2026-12-07 2200; then printf 'FAIL: report was not due with SMTP enabled and ntfy disabled\n' >&2; exit 1; fi
watchdog_report_mark_sent 2026-12-07
if watchdog_report_is_due 2026-12-07 2215; then printf 'FAIL: SMTP-only report was due more than once on the same day\n' >&2; exit 1; fi
SMTP_ENABLED=false MONITORING_LOG_ENABLED=true
if ! watchdog_report_is_due 2026-12-08 2200; then printf 'FAIL: monitoring-log-only daily report was not due\n' >&2; exit 1; fi
MONITORING_LOG_ENABLED=false
if watchdog_report_is_due 2026-12-09 2200; then printf 'FAIL: report was due with every output disabled\n' >&2; exit 1; fi
printf 'Daily report scheduling tests passed.\n'
