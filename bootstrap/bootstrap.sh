#!/usr/bin/env bash
watchdog_bootstrap() {
  source "$WATCHDOG_ROOT/bootstrap/dependencies.sh"
  source "$WATCHDOG_ROOT/bootstrap/config.sh"
  source "$WATCHDOG_ROOT/src/core/application.sh"
  source "$WATCHDOG_ROOT/src/cli/commands.sh"
  source "$WATCHDOG_ROOT/src/cli/main.sh"
  watchdog_load_config
  watchdog_validate_config
}
