#!/usr/bin/env bash
set -Eeuo pipefail

REPOSITORY="https://github.com/maralexofficial/docker-watchdog"
INSTALL_DIR="${DOCKER_WATCHDOG_INSTALL_DIR:-/opt/docker-watchdog}"
BIN_DIR="${DOCKER_WATCHDOG_BIN_DIR:-/usr/local/bin}"
REF="${DOCKER_WATCHDOG_REF:-main}"
TARGET="$BIN_DIR/docker-watchdog"
TEMP_DIR=""

info() { printf '[INFO] %s\n' "$*"; }
success() { printf '[ OK ] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
fail() { printf '[FAIL] %s\n' "$*" >&2; exit 1; }

cleanup() {
  if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then
    rm -rf -- "$TEMP_DIR"
  fi
}
trap cleanup EXIT

if [[ "$(uname -s)" != "Linux" ]]; then
  fail "Docker Watchdog currently supports Linux only."
fi

if [[ "$(id -u)" -ne 0 && ( "$INSTALL_DIR" == "/opt/docker-watchdog" || "$BIN_DIR" == "/usr/local/bin" ) ]]; then
  fail "Run the system-wide installer as root: curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/install.sh | sudo bash"
fi

for command_name in bash tar install ln readlink; do
  command -v "$command_name" >/dev/null 2>&1 || fail "Required command not found: $command_name"
done

SOURCE_ROOT=""
SCRIPT_PATH="${BASH_SOURCE[0]:-}"
if [[ -n "$SCRIPT_PATH" && -f "$SCRIPT_PATH" ]]; then
  SCRIPT_DIR="$(cd -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)"
  if [[ -x "$SCRIPT_DIR/docker-watchdog" && -f "$SCRIPT_DIR/.env.example" ]]; then
    SOURCE_ROOT="$SCRIPT_DIR"
  fi
fi

if [[ -z "$SOURCE_ROOT" ]]; then
  command -v curl >/dev/null 2>&1 || fail "curl is required for online installation."
  info "Downloading Docker Watchdog from GitHub ($REF)..."
  TEMP_DIR="$(mktemp -d)"
  mkdir -p "$TEMP_DIR/source"
  ARCHIVE="$TEMP_DIR/docker-watchdog.tar.gz"
  if ! curl --fail --silent --show-error --location \
    "$REPOSITORY/archive/refs/heads/$REF.tar.gz" -o "$ARCHIVE"; then
    fail "Could not download the repository archive from GitHub."
  fi
  if ! tar -xzf "$ARCHIVE" --strip-components=1 -C "$TEMP_DIR/source"; then
    fail "Could not extract the downloaded repository archive."
  fi
  SOURCE_ROOT="$TEMP_DIR/source"
fi

[[ -x "$SOURCE_ROOT/docker-watchdog" ]] || fail "The Docker Watchdog CLI is missing or not executable."
[[ -f "$SOURCE_ROOT/.env.example" ]] || fail "The configuration template .env.example is missing."
[[ -f "$SOURCE_ROOT/VERSION" ]] || fail "The VERSION file is missing."

info "Preparing installation directory: $INSTALL_DIR"
install -d -m 0755 "$INSTALL_DIR"

SOURCE_REAL="$(cd -- "$SOURCE_ROOT" && pwd -P)"
INSTALL_REAL="$(cd -- "$INSTALL_DIR" && pwd -P)"
if [[ "$SOURCE_REAL" != "$INSTALL_REAL" ]]; then
  tar -C "$SOURCE_ROOT" \
    --exclude=.git \
    --exclude=.env \
    --exclude=var \
    -cf - . | tar -C "$INSTALL_DIR" -xf -
fi

chmod 0755 "$INSTALL_DIR/docker-watchdog" "$INSTALL_DIR/install.sh"
if [[ ! -e "$INSTALL_DIR/.env" ]]; then
  install -m 0600 "$INSTALL_DIR/.env.example" "$INSTALL_DIR/.env"
  success "Created configuration: $INSTALL_DIR/.env"
else
  chmod 0600 "$INSTALL_DIR/.env"
  success "Existing configuration preserved: $INSTALL_DIR/.env"
fi

install -d -m 0755 "$BIN_DIR"
if [[ -L "$TARGET" ]]; then
  EXISTING="$(readlink -f -- "$TARGET" 2>/dev/null || true)"
  if [[ "$EXISTING" != "$INSTALL_DIR/docker-watchdog" ]]; then
    fail "A different command symlink already exists at $TARGET. Remove it manually if you want to replace it."
  fi
elif [[ -e "$TARGET" ]]; then
  fail "Refusing to overwrite an existing file: $TARGET"
else
  ln -s -- "$INSTALL_DIR/docker-watchdog" "$TARGET"
fi

success "Installed Docker Watchdog $(<"$INSTALL_DIR/VERSION")."
success "Command available at: $TARGET"

if command -v docker >/dev/null 2>&1; then
  success "Docker CLI detected."
else
  warn "Docker CLI was not found. Install Docker before running monitoring checks."
fi

printf '\nNext steps:\n'
printf '  1. Review your configuration:  sudo nano %s/.env\n' "$INSTALL_DIR"
printf '  2. Check the installation:    sudo docker-watchdog status\n'
printf '  3. Show available commands:   sudo docker-watchdog help\n'
printf '\nThe installer does not start monitoring or create a scheduled job.\n'
