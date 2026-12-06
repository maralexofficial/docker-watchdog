#!/usr/bin/env bash
watchdog_smtp_notify() {
  [[ "${SMTP_ENABLED:-false}" == "true" ]] || return 0
  source "$WATCHDOG_ROOT/src/integrations/smtp/transport.sh"
  watchdog_smtp_publish "$1" "$2"
}
