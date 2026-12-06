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

# Historical report metrics are built from persisted event records, not one check snapshot.
start="$(date -u -d '2026-12-05 21:00:00' +%s)"
recovered="$(date -u -d '2026-12-05 23:00:00' +%s)"
watchdog_state_set "report-down:web" "$start"
watchdog_report_record down web "$start" 0
watchdog_report_record restart_attempt web "$((start + 60))" 0
watchdog_report_record restart_failed web "$((start + 120))" 0
watchdog_report_record_recovery web "$recovered"
watchdog_report_maintenance_observe proxy true "$((start + 300))"
watchdog_report_maintenance_observe proxy false "$((start + 3900))"
metrics="$(watchdog_report_daily_metrics 2026-12-05 "$recovered")"
[[ "$metrics" == SMTP_ENABLED=false MONITORING_LOG_ENABLED=true
if ! watchdog_report_is_due 2026-12-08 2200; then printf 'FAIL: monitoring-log-only daily report was not due\n' >&2; exit 1; fi
MONITORING_LOG_ENABLED=false
if watchdog_report_is_due 2026-12-09 2200; then printf 'FAIL: report was due with every output disabled\n' >&2; exit 1; fi
printf 'Daily report scheduling tests passed.\n'
1\t1\t1\t1\t0\t1\t7200\t3600\t0\t0' ]] || {
  printf 'FAIL: unexpected historical report metrics: %s\n' "$metrics" >&2; exit 1;
}
report="$(watchdog_report_build_message 2026-12-05 '- web' 1 1 0 0 0 1 0)"
[[ "$report" == *"Recorded downtime: 2h 00m"* ]] || { printf 'FAIL: report omitted downtime duration\n' >&2; exit 1; }
[[ "$report" == *"Failed restart attempts: 1"* ]] || { printf 'FAIL: report omitted failed restart attempts\n' >&2; exit 1; }
[[ "$report" == *"Monitored containers:"* && "$report" == *"- web"* ]] || { printf 'FAIL: report omitted monitored container names\n' >&2; exit 1; }

# An outage that began before midnight contributes only its overlap with the report day.
cross_day_start="$(date -u -d '2026-12-05 23:00:00' +%s)"
cross_day_now="$(date -u -d '2026-12-06 01:00:00' +%s)"
watchdog_state_set "report-down:database" "$cross_day_start"
cross_day_metrics="$(watchdog_report_daily_metrics 2026-12-06 "$cross_day_now")"
[[ "$cross_day_metrics" == SMTP_ENABLED=false MONITORING_LOG_ENABLED=true
if ! watchdog_report_is_due 2026-12-08 2200; then printf 'FAIL: monitoring-log-only daily report was not due\n' >&2; exit 1; fi
MONITORING_LOG_ENABLED=false
if watchdog_report_is_due 2026-12-09 2200; then printf 'FAIL: report was due with every output disabled\n' >&2; exit 1; fi
printf 'Daily report scheduling tests passed.\n'
0\t0\t0\t0\t0\t0\t0\t0\t3600\t0' ]] || {
  printf 'FAIL: cross-day downtime was not calculated correctly: %s\n' "$cross_day_metrics" >&2; exit 1;
}
SMTP_ENABLED=false MONITORING_LOG_ENABLED=true
if ! watchdog_report_is_due 2026-12-08 2200; then printf 'FAIL: monitoring-log-only daily report was not due\n' >&2; exit 1; fi
MONITORING_LOG_ENABLED=false
if watchdog_report_is_due 2026-12-09 2200; then printf 'FAIL: report was due with every output disabled\n' >&2; exit 1; fi
printf 'Daily report scheduling tests passed.\n'
