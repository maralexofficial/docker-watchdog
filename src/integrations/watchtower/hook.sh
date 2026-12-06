#!/bin/sh
set -eu

usage() {
  printf 'Usage: docker-watchdog-watchtower-hook <pre-update|post-update> <container-name>\n' >&2
}

operation="${1:-}"
container_name="${2:-}"
maintenance_dir="${WATCHDOG_MAINTENANCE_DIR:-/run/docker-watchdog/maintenance}"

case "$operation" in
  pre-update|post-update) ;;
  *) usage; exit 2 ;;
esac
case "$container_name" in
  ''|[!A-Za-z0-9]*|*[!A-Za-z0-9_.-]*)
    printf '[ERROR] Invalid Docker container name.\n' >&2
    exit 2
    ;;
esac
if [ -L "$maintenance_dir" ] || { [ -e "$maintenance_dir" ] && [ ! -d "$maintenance_dir" ]; }; then
  printf '[ERROR] Maintenance path must be a real directory, not a symlink or file.\n' >&2
  exit 1
fi

if [ "$operation" = "pre-update" ]; then
  mkdir -p -- "$maintenance_dir"
  [ ! -L "$maintenance_dir" ] && [ -d "$maintenance_dir" ] || {
    printf '[ERROR] Maintenance directory validation failed.\n' >&2
    exit 1
  }
  marker="$maintenance_dir/$container_name.pre-update"
  [ ! -L "$marker" ] || {
    printf '[ERROR] Refusing a symlinked maintenance marker.\n' >&2
    exit 1
  }
  temp_file="$(mktemp "$maintenance_dir/.$container_name.XXXXXX")"
  trap 'rm -f -- "$temp_file"' EXIT HUP INT TERM
  printf 'docker-watchdog-watchtower:v1:%s\n' "$container_name" > "$temp_file"
  chmod 0644 "$temp_file"
  mv -f -- "$temp_file" "$marker"
  trap - EXIT HUP INT TERM
else
  marker="$maintenance_dir/$container_name.pre-update"
  if [ -L "$marker" ]; then
    printf '[ERROR] Refusing to remove a symlinked maintenance marker.\n' >&2
    exit 1
  fi
  rm -f -- "$marker"
fi
