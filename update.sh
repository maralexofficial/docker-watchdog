#!/usr/bin/env bash
set -Eeuo pipefail

# Docker Watchdog updater.
#
# Updates an existing system installation in place. This is the only
# supported way to move an installed host from one version to another:
# re-running install.sh on an existing installation is refused, because
# an installer cannot tell a fresh install from an update and would
# silently re-ask scheduler questions and leave the running broker on
# the old code (systemctl enable --now does not restart a service that
# is already active).
#
# What update.sh does, in order:
#   1. Refuses when no installation (ownership marker) exists.
#   2. Shows installed version -> new version; already up to date exits 0.
#   3. Refuses a downgrade unless --allow-downgrade (or
#      DOCKER_WATCHDOG_ALLOW_DOWNGRADE=true) is given explicitly.
#   4. Backs up .env, VERSION and the ownership marker plus a tarball of
#      the previous program files under backup/<timestamp>/.
#   5. Replaces the program files, preserving .env, scheduler and
#      runtime data (var/, log/).
#   6. Restarts the restricted broker explicitly, waits for its socket.
#   7. Verifies the update with a real `docker-watchdog check`.
# No user data is deleted and no secret is written to any log.

REPOSITORY="https://github.com/maralexofficial/docker-watchdog"
INSTALL_DIR="${DOCKER_WATCHDOG_INSTALL_DIR:-/opt/docker-watchdog}"
BIN_DIR="${DOCKER_WATCHDOG_BIN_DIR:-/usr/local/bin}"
SYSTEMD_DIR="${DOCKER_WATCHDOG_SYSTEMD_DIR:-/etc/systemd/system}"
SYSTEMCTL_BIN="${DOCKER_WATCHDOG_SYSTEMCTL_BIN:-systemctl}"
REF="${DOCKER_WATCHDOG_REF:-main}"
TARGET="$BIN_DIR/docker-watchdog"
UNINSTALL_TARGET="$BIN_DIR/docker-watchdog-uninstall"
ALLOW_DOWNGRADE="${DOCKER_WATCHDOG_ALLOW_DOWNGRADE:-false}"
TEST_UPDATE="${DOCKER_WATCHDOG_TEST_UPDATE:-false}"
TEMP_DIR=""
BACKUP_DIR=""

info() { printf '[INFO] %s\n' "$*"; }
success() { printf '[ OK ] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
fail() { printf '[FAIL] %s\n' "$*" >&2; exit 1; }

updater_error_trap() {
  local exit_code=$?
  trap - ERR
  fail "Update stopped after an unexpected command failure (exit code $exit_code). Review the preceding output."
}
updater_signal_trap() {
  local signal="$1" exit_code="$2"
  trap - "$signal"
  warn "Update aborted by $signal."
  exit "$exit_code"
}
trap updater_error_trap ERR
trap 'updater_signal_trap INT 130' INT
trap 'updater_signal_trap TERM 143' TERM

cleanup() {
  if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then rm -rf -- "$TEMP_DIR"; fi
}
trap cleanup EXIT

usage() {
  printf 'Usage: update.sh [ref] [--allow-downgrade]\n'
  printf '  ref               Git ref to update from (default: main, or $DOCKER_WATCHDOG_REF).\n'
  printf '  --allow-downgrade Allow updating to an older version than the installed one.\n'
}

# Parse a small, fixed argument list. Anything else is rejected so a
# typo cannot silently change what is updated.
REF_FROM_ARG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --allow-downgrade) ALLOW_DOWNGRADE=true; shift ;;
    --*) fail "Unknown option: $1. See update.sh --help." ;;
    *) [[ -z "$REF_FROM_ARG" ]] || fail "Only one ref may be given: $1"; REF_FROM_ARG="$1"; shift ;;
  esac
done
[[ -n "$REF_FROM_ARG" ]] && REF="$REF_FROM_ARG"

# compare_versions A B: prints -1 if A < B, 0 if equal, 1 if A > B.
# Only plain MAJOR.MINOR.PATCH is accepted; anything else fails earlier.
compare_versions() {
  local a="$1" b="$2" i a_part b_part
  local -a a_parts b_parts
  IFS='.' read -r -a a_parts <<< "$a"
  IFS='.' read -r -a b_parts <<< "$b"
  for i in 0 1 2; do
    a_part="${a_parts[$i]:-0}"
    b_part="${b_parts[$i]:-0}"
    [[ "$a_part" =~ ^[0-9]+$ && "$b_part" =~ ^[0-9]+$ ]] || fail "Invalid version component in '$a' or '$b'."
    if [[ "$a_part" -lt "$b_part" ]]; then printf '%s' '-1'; return 0; fi
    if [[ "$a_part" -gt "$b_part" ]]; then printf '%s' '1'; return 0; fi
  done
  printf '%s' '0'
}

read_socket_path() {
  local line value=""
  if [[ -f "$INSTALL_DIR/.env" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ "$line" =~ ^[[:space:]]*WATCHDOG_BROKER_SOCKET[[:space:]]*=[[:space:]]*(.*)$ ]] || continue
      value="${BASH_REMATCH[1]}"
      value="${value%$'\r'}"
      value="${value#\"}"; value="${value%\"}"
      value="${value#\'}"; value="${value%\'}"
    done < "$INSTALL_DIR/.env"
  fi
  printf '%s' "${value:-/run/docker-watchdog/broker.sock}"
}

if [[ "$(uname -s)" != "Linux" ]]; then fail "Docker Watchdog currently supports Linux only."; fi
if [[ "$(id -u)" -ne 0 && ( "$INSTALL_DIR" == "/opt/docker-watchdog" || "$BIN_DIR" == "/usr/local/bin" || "$SYSTEMD_DIR" == "/etc/systemd/system" ) ]]; then
  fail "Run the updater as root: curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/update.sh | sudo bash"
fi

for command_name in bash tar install ln readlink; do
  command -v "$command_name" >/dev/null 2>&1 || fail "Required command not found: $command_name"
done

if [[ "$TEST_UPDATE" != "true" ]]; then
  [[ "$INSTALL_DIR" == "/opt/docker-watchdog" ]] || fail "Refusing a non-standard installation directory outside test mode: $INSTALL_DIR"
  [[ "$BIN_DIR" == "/usr/local/bin" && "$SYSTEMD_DIR" == "/etc/systemd/system" ]] || fail "Refusing overridden system paths outside test mode."
fi
[[ "$INSTALL_DIR" == /* && "$INSTALL_DIR" != "/" && "$INSTALL_DIR" != "/opt" && "$INSTALL_DIR" != "/usr" && "$INSTALL_DIR" != "/usr/local" && "$INSTALL_DIR" != "/var" && "$INSTALL_DIR" != "/etc" ]] || fail "Unsafe installation directory path: $INSTALL_DIR"
[[ "${INSTALL_DIR##*/}" == "docker-watchdog" ]] || fail "Installation directory must be named docker-watchdog."
[[ ! -L "$INSTALL_DIR" ]] || fail "Refusing a symlinked installation directory: $INSTALL_DIR"

# 1. An update requires an existing, owned installation. Anything else
# is a first install and belongs to install.sh.
MARKER="$INSTALL_DIR/.docker-watchdog-install"
if [[ ! -f "$MARKER" || -L "$MARKER" ]]; then
  fail "No Docker Watchdog system installation found at $INSTALL_DIR (ownership marker missing). Run install.sh for a first installation."
fi
[[ "$(head -n 1 "$MARKER")" == "docker-watchdog:system:v1" ]] || fail "Installation ownership marker is invalid: $MARKER"
[[ -f "$INSTALL_DIR/VERSION" && ! -L "$INSTALL_DIR/VERSION" ]] || fail "Installed VERSION file is missing or unsafe: $INSTALL_DIR/VERSION"
OLD_VERSION="$(<"$INSTALL_DIR/VERSION")"
OLD_VERSION="${OLD_VERSION//[[:space:]]/}"
[[ "$OLD_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Installed version is not a plain MAJOR.MINOR.PATCH version: $OLD_VERSION"

# Resolve the update source: an explicit source directory (offline/test
# hook), the checkout this script runs from, or a GitHub tarball.
SOURCE_ROOT=""
SCRIPT_PATH="${BASH_SOURCE[0]:-}"
if [[ -n "${DOCKER_WATCHDOG_UPDATE_SOURCE_DIR:-}" ]]; then
  SOURCE_ROOT="$DOCKER_WATCHDOG_UPDATE_SOURCE_DIR"
  [[ -d "$SOURCE_ROOT" ]] || fail "Update source directory does not exist: $SOURCE_ROOT"
elif [[ -n "$SCRIPT_PATH" && -f "$SCRIPT_PATH" ]]; then
  SCRIPT_DIR="$(cd -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)"
  INSTALL_REAL="$(cd -- "$INSTALL_DIR" && pwd -P)"
  # When update.sh runs from the installed directory itself, that copy
  # is the installed version, not an update source.
  if [[ "$SCRIPT_DIR" != "$INSTALL_REAL" && -x "$SCRIPT_DIR/docker-watchdog" && -f "$SCRIPT_DIR/.env.example" ]]; then
    SOURCE_ROOT="$SCRIPT_DIR"
  fi
fi

if [[ -z "$SOURCE_ROOT" ]]; then
  command -v curl >/dev/null 2>&1 || fail "curl is required for online updates."
  info "Downloading Docker Watchdog from GitHub ($REF)..."
  TEMP_DIR="$(mktemp -d)"
  mkdir -p "$TEMP_DIR/source"
  ARCHIVE="$TEMP_DIR/docker-watchdog.tar.gz"
  [[ "$REF" =~ ^[A-Za-z0-9._/-]+$ && "$REF" != *".."* ]] || fail "Invalid source ref: $REF"
  curl --fail --silent --show-error --location "$REPOSITORY/archive/$REF.tar.gz" -o "$ARCHIVE" || fail "Could not download the repository archive from GitHub."
  tar -xzf "$ARCHIVE" --strip-components=1 -C "$TEMP_DIR/source" || fail "Could not extract the downloaded repository archive."
  SOURCE_ROOT="$TEMP_DIR/source"
fi

[[ -x "$SOURCE_ROOT/docker-watchdog" ]] || fail "The Docker Watchdog CLI is missing or not executable in the update source."
[[ -f "$SOURCE_ROOT/.env.example" ]] || fail "The configuration template .env.example is missing in the update source."
[[ -f "$SOURCE_ROOT/VERSION" ]] || fail "The VERSION file is missing in the update source."
[[ -f "$SOURCE_ROOT/uninstall.sh" ]] || fail "The uninstaller is missing in the update source."
[[ -f "$SOURCE_ROOT/update.sh" ]] || fail "The updater is missing in the update source."
[[ -f "$SOURCE_ROOT/install.sh" ]] || fail "The installer is missing in the update source."
NEW_VERSION="$(<"$SOURCE_ROOT/VERSION")"
NEW_VERSION="${NEW_VERSION//[[:space:]]/}"
[[ "$NEW_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Update source version is not a plain MAJOR.MINOR.PATCH version: $NEW_VERSION"

# 2/3. Version decision before anything is changed or backed up.
info "Installed version: $OLD_VERSION; update source version: $NEW_VERSION."
COMPARISON="$(compare_versions "$NEW_VERSION" "$OLD_VERSION")"
if [[ "$COMPARISON" == "0" ]]; then
  success "Docker Watchdog $OLD_VERSION is already up to date. Nothing to do."
  exit 0
fi
if [[ "$COMPARISON" == "-1" && "$ALLOW_DOWNGRADE" != "true" ]]; then
  fail "Refusing downgrade from $OLD_VERSION to $NEW_VERSION. Pass --allow-downgrade (or DOCKER_WATCHDOG_ALLOW_DOWNGRADE=true) to update anyway."
fi
if [[ "$COMPARISON" == "-1" ]]; then
  warn "Downgrading from $OLD_VERSION to $NEW_VERSION as explicitly requested."
else
  info "Updating Docker Watchdog from $OLD_VERSION to $NEW_VERSION."
fi

# 4. Backup before replacing anything. .env is copied separately (never
# into the program tarball) so no secret lands in a shared archive;
# var/ and log/ are runtime data, stay in place and are not backed up.
BACKUP_DIR="$INSTALL_DIR/backup/$(date +%Y%m%d-%H%M%S)"
install -d -m 0755 "$BACKUP_DIR"
if [[ -f "$INSTALL_DIR/.env" ]]; then install -m 0600 "$INSTALL_DIR/.env" "$BACKUP_DIR/.env"; fi
install -m 0600 "$INSTALL_DIR/VERSION" "$BACKUP_DIR/VERSION"
install -m 0600 "$MARKER" "$BACKUP_DIR/.docker-watchdog-install"
tar -C "$INSTALL_DIR" --exclude=backup --exclude=var --exclude=log --exclude=.env -cf "$BACKUP_DIR/files.tar" . || fail "Could not back up the previous installation."
chmod 0600 "$BACKUP_DIR/files.tar"
success "Backup created: $BACKUP_DIR"

# 5. Replace program files. .env and var/ are excluded, so configuration
# and runtime state survive; the scheduler is never re-asked.
SOURCE_REAL="$(cd -- "$SOURCE_ROOT" && pwd -P)"
INSTALL_REAL="$(cd -- "$INSTALL_DIR" && pwd -P)"
if [[ "$SOURCE_REAL" != "$INSTALL_REAL" ]]; then
  tar -C "$SOURCE_ROOT" --exclude=.git --exclude=.env --exclude=var --exclude=backup -cf - . | tar -C "$INSTALL_DIR" -xf -
fi
chmod 0755 "$INSTALL_DIR/docker-watchdog" "$INSTALL_DIR/install.sh" "$INSTALL_DIR/uninstall.sh" "$INSTALL_DIR/update.sh"
if [[ ! -e "$INSTALL_DIR/.env" ]]; then
  install -m 0600 "$INSTALL_DIR/.env.example" "$INSTALL_DIR/.env"
  warn "No configuration existed; created a fresh one from .env.example: $INSTALL_DIR/.env"
else
  chmod 0600 "$INSTALL_DIR/.env"
fi
success "Existing configuration preserved: $INSTALL_DIR/.env"
success "Scheduler left unchanged."

install -d -m 0755 "$BIN_DIR"
for command_target in "$TARGET" "$UNINSTALL_TARGET"; do
  command_name="$(basename "$command_target")"
  source_name="$INSTALL_DIR/$([[ "$command_name" == "docker-watchdog" ]] && printf 'docker-watchdog' || printf 'uninstall.sh')"
  if [[ -L "$command_target" ]]; then
    existing="$(readlink -f -- "$command_target" 2>/dev/null || true)"
    [[ "$existing" == "$source_name" ]] || fail "A different command symlink already exists at $command_target."
  elif [[ -e "$command_target" ]]; then
    fail "Refusing to overwrite an existing file: $command_target"
  else
    ln -s -- "$source_name" "$command_target"
  fi
done

# 6. Restart the broker explicitly. enable --now alone does not restart
# an already-running broker, so the new broker code would otherwise
# never take effect (this is what the live 1.2.1 update hit).
if [[ "$TEST_UPDATE" == "true" ]]; then
  "$SYSTEMCTL_BIN" daemon-reload
  "$SYSTEMCTL_BIN" restart docker-watchdog-broker.service
  success "Restricted Docker broker restarted (test mode: mocked systemctl)."
else
  [[ -f "$INSTALL_DIR/bootstrap/broker.sh" && ! -L "$INSTALL_DIR/bootstrap/broker.sh" ]] || fail "Shared restricted broker implementation is missing after the update."
  # shellcheck source=bootstrap/broker.sh
  source "$INSTALL_DIR/bootstrap/broker.sh"
  info "Restarting the restricted Docker broker through the shared installer..."
  DOCKER_WATCHDOG_INSTALL_DIR="$INSTALL_DIR" \
    DOCKER_WATCHDOG_CLIENT_USER="docker-watchdog" \
    watchdog_install_broker
  SOCKET_PATH="$(read_socket_path)"
  socket_ready=false
  for _ in $(seq 1 30); do
    if [[ -S "$SOCKET_PATH" ]]; then socket_ready=true; break; fi
    sleep 1
  done
  if [[ "$socket_ready" == true ]]; then
    success "Docker action broker socket is available: $SOCKET_PATH"
  else
    warn "Docker action broker socket did not appear within 30 seconds: $SOCKET_PATH. The verification check below will report the real state."
  fi
fi

# 7. Verify with a real check. A failed verification is a failed update:
# files are already replaced, so the backup path is printed for a
# manual restore instead of silently continuing.
if [[ -n "${DOCKER_WATCHDOG_UPDATE_VERIFY_COMMAND:-}" ]]; then
  info "Verifying the update with the configured verification command..."
  if bash -c "$DOCKER_WATCHDOG_UPDATE_VERIFY_COMMAND"; then
    success "Update verification passed."
  else
    fail "Update verification failed. Program files were already replaced; the backup is at $BACKUP_DIR."
  fi
elif [[ "$TEST_UPDATE" == "true" ]]; then
  info "Verifying the update (test mode: CLI version only, no broker needed)..."
  if [[ "$("$TARGET" version)" == "$NEW_VERSION" ]]; then
    success "Update verification passed."
  else
    fail "Update verification failed: installed CLI does not report $NEW_VERSION. The backup is at $BACKUP_DIR."
  fi
else
  info "Verifying the update with a real check..."
  if "$TARGET" check; then
    success "Update verification passed."
  else
    fail "Update verification failed (docker-watchdog check). Program files were already replaced; the backup is at $BACKUP_DIR."
  fi
fi

success "Updated Docker Watchdog from $OLD_VERSION to $NEW_VERSION."
success "Backup: $BACKUP_DIR"
success "Command: $TARGET"
