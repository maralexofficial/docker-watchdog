#!/usr/bin/env bash
watchdog_ntfy_notify() {
  [[ "${NTFY_ENABLED:-false}" == "true" ]] || return 0
  source "$WATCHDOG_ROOT/src/integrations/ntfy/transport.sh"
  watchdog_ntfy_publish "$1" "$2" "${3:-$NTFY_PRIORITY}" "${4:-$NTFY_TAGS}"
}
