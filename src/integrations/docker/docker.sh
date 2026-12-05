#!/usr/bin/env bash

: "${WATCHDOG_DOCKER_BIN:=docker}"

watchdog_docker_require() {
  command -v "$WATCHDOG_DOCKER_BIN" >/dev/null 2>&1 || {
    watchdog_error "Docker command not found: $WATCHDOG_DOCKER_BIN"
    return 1
  }
}

watchdog_docker_daemon_available() {
  "$WATCHDOG_DOCKER_BIN" info >/dev/null 2>&1
}

watchdog_docker_list_monitored() {
  local label="$1"
  "$WATCHDOG_DOCKER_BIN" ps -aq --filter "label=${label}=true"
}

watchdog_docker_inspect_format() {
  local format="$1" container_id="$2"
  "$WATCHDOG_DOCKER_BIN" inspect --format "$format" "$container_id" 2>/dev/null
}

watchdog_docker_container_name() {
  local name
  name="$(watchdog_docker_inspect_format '{{.Name}}' "$1")" || return 1
  printf '%s\\n' "${name#/}"
}

watchdog_docker_container_state() {
  local container_id="$1" status health
  status="$(watchdog_docker_inspect_format '{{.State.Status}}' "$container_id")" || {
    printf 'unknown\\n'
    return 0
  }
  health="$(watchdog_docker_inspect_format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$container_id")" || {
    printf 'unknown\\n'
    return 0
  }

  if [[ "$status" != "running" || "$health" == "unhealthy" ]]; then
    printf 'down\\n'
  elif [[ "$health" == "starting" ]]; then
    printf 'starting\\n'
  else
    printf 'up\\n'
  fi
}

watchdog_docker_container_label() {
  local label="$2"
  watchdog_docker_inspect_format "{{index .Config.Labels \\"$label\\"}}" "$1"
}

watchdog_docker_restart() {
  "$WATCHDOG_DOCKER_BIN" restart "$1"
}
