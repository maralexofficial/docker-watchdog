#!/usr/bin/env bash

watchdog_event_output_enabled() {
  [[ "${MONITORING_LOG_ENABLED:-true}" == true || "${NTFY_ENABLED:-false}" == true || "${SMTP_ENABLED:-false}" == true ]]
}
watchdog_notifications_enabled() { watchdog_event_output_enabled; }

watchdog_report_day_bounds() {
  local report_date="$1" start end
  start="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date -d "$report_date 00:00:00" +%s)" || return 1
  end="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date -d "$report_date 00:00:00 tomorrow" +%s)" || return 1
  printf '%s %s\n' "$start" "$end"
}

watchdog_report_overlap_seconds() {
  local started="$1" ended="$2" report_date="$3" bounds day_start day_end overlap_start overlap_end
  bounds="$(watchdog_report_day_bounds "$report_date")" || { printf '0\n'; return 0; }
  read -r day_start day_end <<< "$bounds"
  overlap_start=$(( started > day_start ? started : day_start ))
  overlap_end=$(( ended < day_end ? ended : day_end ))
  (( overlap_end > overlap_start )) && printf '%s\n' "$((overlap_end - overlap_start))" || printf '0\n'
}

watchdog_report_record() {
  local event="$1" container="${2:-system}" timestamp duration="${4:-0}"
  timestamp="${3:-$(date +%s)}"
  local report_date report_dir report_file
  [[ "$timestamp" =~ ^[0-9]+$ && "$duration" =~ ^[0-9]+$ ]] || return 1
  report_date="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date -d "@$timestamp" '+%Y-%m-%d')" || return 1
  report_dir="$WATCHDOG_STATE_DIR/reports"
  mkdir -p -- "$report_dir" && chmod 0700 -- "$report_dir" || return 1
  report_file="$report_dir/$report_date.tsv"
  printf '%s\t%s\t%s\t%s\n' "$event" "$timestamp" "$container" "$duration" >> "$report_file"
}

watchdog_report_record_recovery() {
  local container="$1" timestamp started duration report_date
  timestamp="${2:-$(date +%s)}"
  started="$(watchdog_state_get "report-down:$container" 2>/dev/null || true)"
  report_date="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date -d "@$timestamp" '+%Y-%m-%d')" || return 1
  duration=0
  if [[ "$started" =~ ^[0-9]+$ ]]; then
    duration="$(watchdog_report_overlap_seconds "$started" "$timestamp" "$report_date")" || duration=0
    watchdog_state_remove "report-down:$container" || true
  fi
  watchdog_report_record recovered "$container" "$timestamp" "$duration"
}

watchdog_report_maintenance_observe() {
  local container="$1" active="$2" timestamp started duration report_date
  timestamp="${3:-$(date +%s)}"
  report_date="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date -d "@$timestamp" '+%Y-%m-%d')" || return 1
  started="$(watchdog_state_get "report-maintenance:$container" 2>/dev/null || true)"
  if [[ "$active" == true ]]; then
    if [[ ! "$started" =~ ^[0-9]+$ ]]; then
      watchdog_state_set "report-maintenance:$container" "$timestamp" || return 1
      watchdog_report_record maintenance_started "$container" "$timestamp" 0
    fi
  elif [[ "$started" =~ ^[0-9]+$ ]]; then
    duration="$(watchdog_report_overlap_seconds "$started" "$timestamp" "$report_date")" || duration=0
    watchdog_report_record maintenance_ended "$container" "$timestamp" "$duration" || return 1
    watchdog_state_remove "report-maintenance:$container" || return 1
  fi
}

watchdog_report_container_summary() {
  local report_date="$1" report_file summary
  report_file="$WATCHDOG_STATE_DIR/reports/$report_date.tsv"
  if [[ ! -f "$report_file" ]]; then
    printf '(no container events recorded)'
    return 0
  fi
  summary="$(awk -F '\t' '
    $3 != "" {
      name = $3
      seen[name] = 1
      if ($1 == "down") down[name]++
      else if ($1 == "recovered") recovered[name]++
      else if ($1 == "restart_attempt") attempts[name]++
      else if ($1 == "restart_failed") failed[name]++
      else if ($1 == "recovery_exhausted") exhausted[name]++
      else if ($1 == "maintenance_started") maintenance[name]++
    }
    END {
      for (name in seen)
        printf "- %s: %d down, %d recovered, %d restart attempts, %d failed restarts, %d recovery limits, %d Watchtower sessions\n", name, down[name], recovered[name], attempts[name], failed[name], exhausted[name], maintenance[name]
    }' "$report_file" | LC_ALL=C sort)"
  [[ -n "$summary" ]] && printf '%s' "$summary" || printf '(no container events recorded)'
}

watchdog_report_cleanup() {
  local retention="${WATCHDOG_REPORT_RETENTION_DAYS:-90}" report_dir="$WATCHDOG_STATE_DIR/reports"
  [[ -d "$report_dir" ]] || return 0
  find "$report_dir" -type f -name '20??-??-??.tsv' -mtime "+$retention" -delete
}

watchdog_report_format_duration() {
  local seconds="${1:-0}" hours minutes remainder
  [[ "$seconds" =~ ^[0-9]+$ ]] || seconds=0
  hours=$((seconds / 3600)); minutes=$(((seconds % 3600) / 60)); remainder=$((seconds % 60))
  if (( hours > 0 )); then printf '%dh %02dm' "$hours" "$minutes"
  elif (( minutes > 0 )); then printf '%dm %02ds' "$minutes" "$remainder"
  else printf '%ds' "$remainder"; fi
}

watchdog_report_daily_metrics() {
  local report_date="$1" now report_file
  now="${2:-$(date +%s)}"
  report_file="$WATCHDOG_STATE_DIR/reports/$report_date.tsv"
  local ongoing_seconds=0 ongoing_maintenance=0 metrics
  if [[ -f "$report_file" ]]; then
    metrics="$(awk -F '\t' '
      $1 == "down" { down++ }
      $1 == "recovered" { recovered++; downtime += $4 }
      $1 == "restart_attempt" { attempts++ }
      $1 == "restart_failed" { failed++ }
      $1 == "recovery_exhausted" { exhausted++ }
      $1 == "maintenance_started" { maintenance++ }
      $1 == "maintenance_ended" { maintenance_seconds += $4 }
      END { printf "%d|%d|%d|%d|%d|%d|%d|%d\n", down, recovered, attempts, failed, exhausted, maintenance, downtime, maintenance_seconds }' "$report_file")"
  else
    metrics="0|0|0|0|0|0|0|0"
  fi
  local down recovered attempts failed exhausted maintenance downtime maintenance_seconds
  IFS='|' read -r down recovered attempts failed exhausted maintenance downtime maintenance_seconds <<< "$metrics"
  local state_file state_value
  shopt -s nullglob
  for state_file in "$WATCHDOG_STATE_DIR"/report-down_*.state; do
    state_value="$(<"$state_file")"
    if [[ "$state_value" =~ ^[0-9]+$ ]]; then
      ongoing_seconds=$((ongoing_seconds + $(watchdog_report_overlap_seconds "$state_value" "$now" "$report_date")))
    fi
  done
  for state_file in "$WATCHDOG_STATE_DIR"/report-maintenance_*.state; do
    state_value="$(<"$state_file")"
    if [[ "$state_value" =~ ^[0-9]+$ ]]; then
      ongoing_maintenance=$((ongoing_maintenance + $(watchdog_report_overlap_seconds "$state_value" "$now" "$report_date")))
    fi
  done
  shopt -u nullglob
  printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$down" "$recovered" "$attempts" "$failed" "$exhausted" "$maintenance" "$downtime" "$maintenance_seconds" "$ongoing_seconds" "$ongoing_maintenance"
}

watchdog_report_build_message() {
  local report_date="$1" monitored_names="$2" monitored="$3" running="$4" down_now="$5" unknown="$6" maintenance_now="$7"
  local metrics down_events recovered attempts failed exhausted maintenance downtime maintenance_seconds ongoing ongoing_maintenance container_summary
  metrics="$(watchdog_report_daily_metrics "$report_date")" || return 1
  IFS='|' read -r down_events recovered attempts failed exhausted maintenance downtime maintenance_seconds ongoing ongoing_maintenance <<< "$metrics"
  [[ -n "$monitored_names" ]] || monitored_names="(none)"
  container_summary="$(watchdog_report_container_summary "$report_date")" || return 1
  printf 'Docker Watchdog daily report\nHost: %s\nDate: %s\n\nCURRENT STATUS\nMonitored containers: %s\n%s\nRunning: %s\nDown: %s\nUnknown or starting: %s\nWatchtower maintenance now: %s\n\nDAILY HISTORY\nContainer down events: %s\nContainer recoveries: %s\nAutomatic restart attempts: %s\nFailed restart attempts: %s\nRecovery limits reached: %s\nWatchtower maintenance sessions: %s\nRecorded downtime: %s\nOngoing downtime today: %s\nRecorded Watchtower maintenance: %s\nOngoing Watchtower maintenance today: %s\n\nPER-CONTAINER EVENTS\n%s\n' \
    "$(hostname)" "$report_date" "$monitored" "$monitored_names" "$running" "$down_now" "$unknown" "$maintenance_now" \
    "$down_events" "$recovered" "$attempts" "$failed" "$exhausted" "$maintenance" \
    "$(watchdog_report_format_duration "$downtime")" "$(watchdog_report_format_duration "$ongoing")" \
    "$(watchdog_report_format_duration "$maintenance_seconds")" "$(watchdog_report_format_duration "$ongoing_maintenance")" "$container_summary"
}

watchdog_report_is_due() {
  local report_date="${1:-}" report_time="${2:-}" threshold
  watchdog_event_output_enabled || return 1
  [[ -n "$report_date" ]] || report_date="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date '+%Y-%m-%d')" || return 1
  [[ -n "$report_time" ]] || report_time="$(TZ="${WATCHDOG_TIMEZONE:-Europe/Berlin}" date '+%H%M')" || return 1
  threshold="${WATCHDOG_DAILY_REPORT_TIME//:/}"
  [[ "$report_time" =~ ^[0-9]{4}$ && "$threshold" =~ ^[0-9]{4}$ ]] || return 1
  (( 10#$report_time >= 10#$threshold )) || return 1
  local last_report_date
  last_report_date="$(watchdog_state_get "daily-report" 2>/dev/null || true)"
  [[ "$last_report_date" != "$report_date" ]]
}
watchdog_report_mark_sent() { watchdog_state_set "daily-report" "$1"; }
