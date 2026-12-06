#!/usr/bin/env bash

watchdog_bootstrap() {
  source "$WATCHDOG_ROOT/bootstrap/dependencies.sh"
  source "$WATCHDOG_ROOT/bootstrap/config.sh"
  source "$WATCHDOG_ROOT/src/core/logger.sh"
  source "$WATCHDOG_ROOT/src/core/errors.sh"
  source "$WATCHDOG_ROOT/src/core/lock.sh"
  source "$WATCHDOG_ROOT/src/core/state.sh"
  source "$WATCHDOG_ROOT/src/core/recovery.sh"
  source "$WATCHDOG_ROOT/src/core/reports.sh"
  source "$WATCHDOG_ROOT/src/integrations/ntfy/ntfy.sh"
  source "$WATCHDOG_ROOT/src/integrations/smtp/smtp.sh"
  source "$WATCHDOG_ROOT/src/core/notifications.sh"
  source "$WATCHDOG_ROOT/src/integrations/docker/docker.sh"
  source "$WATCHDOG_ROOT/src/integrations/watchtower/watchtower.sh"
  source "$WATCHDOG_ROOT/src/core/application.sh"
  source "$WATCHDOG_ROOT/src/cli/commands.sh"
  source "$WATCHDOG_ROOT/src/cli/main.sh"

  watchdog_load_config
  watchdog_validate_config
}
