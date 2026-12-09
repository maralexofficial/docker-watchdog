#!/usr/bin/env bash

: "${WATCHDOG_ROOT:=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)}"
: "${WATCHDOG_BROKER_SOCKET:=/run/docker-watchdog/broker.sock}"
: "${WATCHDOG_BROKER_CLIENT:=${WATCHDOG_ROOT}/src/integrations/docker/broker_client.py}"
: "${WATCHDOG_PYTHON_BIN:=python3}"

watchdog_docker_require() {
  command -v "$WATCHDOG_PYTHON_BIN" >/dev/null 2>&1 || {
    watchdog_error "Python 3 is required for the Docker action broker."
    return 1
  }
  [[ -f "$WATCHDOG_BROKER_CLIENT" && ! -L "$WATCHDOG_BROKER_CLIENT" ]] || {
    watchdog_error "Docker action broker client is missing or unsafe: $WATCHDOG_BROKER_CLIENT"
    return 1
  }
  [[ -S "$WATCHDOG_BROKER_SOCKET" ]] || {
    watchdog_error "Docker action broker socket is unavailable: $WATCHDOG_BROKER_SOCKET"
    return 1
  }
}

watchdog_docker_call() {
  "$WATCHDOG_PYTHON_BIN" "$WATCHDOG_BROKER_CLIENT" --socket "$WATCHDOG_BROKER_SOCKET" "$@"
}

WATCHDOG_DOCKER_LAST_ERROR=""

watchdog_docker_daemon_available() {
  local output
  WATCHDOG_DOCKER_LAST_ERROR=""
  # Capture the broker client's stderr: it carries the concrete reason
  # (e.g. "Unauthorized broker client"), which would otherwise be lost
  # behind the generic "Docker daemon is unavailable." message.
  output="$(watchdog_docker_call list --ids-only 2>&1)" || {
    WATCHDOG_DOCKER_LAST_ERROR="$output"
    return 1
  }
}

watchdog_docker_daemon_error() {
  # Report the concrete broker/Docker reason instead of always blaming a
  # dead Docker daemon: a rejected user looked identical to a dead daemon.
  local detail="${WATCHDOG_DOCKER_LAST_ERROR#docker-watchdog broker client: }"
  case "$detail" in
    *"Unauthorized broker client"*)
      watchdog_error "Docker action broker rejected this user (UID ${EUID:-unknown}). Only the watchdog user and root may use the broker."
      ;;
    *"Docker Engine socket is unavailable"*|*"Docker Engine endpoint"*|*"Docker API request failed"*|*"Docker daemon returned"*)
      watchdog_error "Docker daemon is unavailable: $detail"
      ;;
    ?*)
      watchdog_error "Docker action broker is unavailable: $detail"
      ;;
    *)
      watchdog_error "Docker daemon is unavailable."
      ;;
  esac
}

watchdog_docker_list_monitored() {
  local label="$1"
  [[ "$label" == "$WATCHDOG_LABEL" ]] || {
    watchdog_error "Requested Docker label does not match the broker policy."
    return 1
  }
  watchdog_docker_call list --ids-only
}

watchdog_docker_container_name() {
  watchdog_docker_call inspect "$1" --field name
}

watchdog_docker_container_state() {
  local container_id="$1" status health
  status="$(watchdog_docker_call inspect "$container_id" --field status)" || {
    printf 'unknown\n'
    return 0
  }
  health="$(watchdog_docker_call inspect "$container_id" --field health)" || {
    printf 'unknown\n'
    return 0
  }
  if [[ "$status" != "running" || "$health" == "unhealthy" ]]; then
    printf 'down\n'
  elif [[ "$health" == "starting" ]]; then
    printf 'starting\n'
  else
    printf 'up\n'
  fi
}

watchdog_docker_container_label() {
  local label="$2"
  [[ "$label" == "$WATCHDOG_RESTART_LABEL" ]] || return 1
  watchdog_docker_call inspect "$1" --field restart_allowed
}

watchdog_docker_restart() {
  watchdog_docker_call restart "$1"
}
