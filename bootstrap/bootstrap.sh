#!/usr/bin/env bash
watchdog_bootstrap() {
  local component
  local -a components=(
    bootstrap/dependencies.sh bootstrap/config.sh
    src/core/logger.sh src/core/errors.sh src/core/lock.sh src/core/state.sh
    src/core/recovery.sh src/core/recovery_workflow.sh src/core/reports.sh src/core/message_templates.sh
    src/core/container_monitor.sh src/core/daily_report.sh
    src/integrations/ntfy/ntfy.sh src/integrations/smtp/smtp.sh
    src/core/notifications.sh src/integrations/docker/docker.sh
    src/integrations/watchtower/watchtower.sh src/core/application.sh
    src/cli/commands.sh src/cli/main.sh
  )
  for component in "${components[@]}"; do
    # shellcheck disable=SC1090
    if ! source "$WATCHDOG_ROOT/$component"; then
      export WATCHDOG_ERROR_REPORTED=1
      printf '[ERROR] Failed to load runtime component: %s\n' "$component" >&2
      return 1
    fi
  done
  watchdog_load_config || return $?
  watchdog_validate_config || return $?
}
