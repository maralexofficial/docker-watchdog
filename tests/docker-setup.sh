#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

# The setup assistant must never create a deployment when invoked without root.
if [[ "$(id -u)" -ne 0 ]]; then
  if output="$(bash "$ROOT/docker-setup.sh" 2>&1)"; then
    fail "Docker setup unexpectedly succeeded without root privileges"
  fi
  [[ "$output" == *"Run this setup as root"* ]] || fail "non-root setup returned an unexpected error: $output"
  [[ ! -e /opt/docker-watchdog-container ]] || fail "non-root setup created the production install root"
  printf 'PASS: Docker setup rejects unprivileged execution without side effects\n'
  exit 0
fi

# Root-run CI can validate input rejection before any host dependency or resource
# is touched. These cases intentionally stop before account/broker/Docker setup.
if output="$(WATCHDOG_CONTAINER_UID=invalid bash "$ROOT/docker-setup.sh" 2>&1)"; then
  fail "Docker setup accepted a non-numeric container UID"
fi
[[ "$output" == *"UID and GID must be numeric"* ]] || fail "invalid UID returned an unexpected error: $output"

if output="$(DOCKER_WATCHDOG_DOCKER_INSTALL_DIR=/ bash "$ROOT/docker-setup.sh" 2>&1)"; then
  fail "Docker setup accepted the filesystem root as its installation directory"
fi
[[ "$output" == *"Unsafe Docker installation path"* ]] || fail "unsafe install path returned an unexpected error: $output"

if output="$(WATCHDOG_CONTAINER_UID=999 bash "$ROOT/docker-setup.sh" 2>&1)"; then
  fail "Docker setup accepted a system-reserved container UID"
fi
[[ "$output" == *"UID must be between 1000 and 2147483647"* ]] || fail "reserved UID returned an unexpected error: $output"

printf 'PASS: Docker setup rejects invalid identity and unsafe paths before host changes\n'

# Full positive and repeatability coverage with isolated command shims.
MOCK_ROOT="$TEMP_DIR/mock"
MOCK_BIN="$MOCK_ROOT/bin"
INSTALL_ROOT="$MOCK_ROOT/opt/docker-watchdog-container"
RUNTIME_DIR="$MOCK_ROOT/run/docker-watchdog"
BROKER_DIR="$MOCK_ROOT/usr/libexec/docker-watchdog"
UNIT_DIR="$MOCK_ROOT/etc/systemd/system"
mkdir -p "$MOCK_BIN" "$RUNTIME_DIR" "$BROKER_DIR" "$UNIT_DIR" "$MOCK_ROOT/state"
# broker.sh requires an existing broker directory to be exactly root:0755.
# mkdir honours the caller's umask (e.g. 0007 creates 0770), so pin the mode
# explicitly to keep this test independent of the ambient umask.
chmod 0755 "$BROKER_DIR"
export MOCK_ROOT INSTALL_ROOT RUNTIME_DIR BROKER_DIR UNIT_DIR
export MOCK_STATE="$MOCK_ROOT/state" MOCK_DOCKER_LOG="$MOCK_ROOT/docker.log"
export DOCKER_WATCHDOG_DOCKER_INSTALL_DIR="$INSTALL_ROOT"
export DOCKER_WATCHDOG_BROKER_MARKER="$BROKER_DIR/.docker-watchdog-broker"
export DOCKER_WATCHDOG_BROKER_LIBEXEC_DIR="$BROKER_DIR"
export DOCKER_WATCHDOG_BROKER_PROGRAM="$BROKER_DIR/broker.py"
export DOCKER_WATCHDOG_SYSTEMD_DIR="$UNIT_DIR"
export DOCKER_WATCHDOG_RUNTIME_DIR="$RUNTIME_DIR"
cat > "$MOCK_BIN/getent" <<'GETENT'
#!/usr/bin/env bash
case "$1:$2" in
  passwd:10001) [[ -f "$MOCK_STATE/user" ]] && printf 'docker-watchdog-container:x:10001:10001::/nonexistent:/usr/sbin/nologin' ;;
  group:10001|group:docker-watchdog-container) [[ -f "$MOCK_STATE/group" ]] && printf 'docker-watchdog-container:x:10001:' ;;
  group:docker-watchdog) printf 'docker-watchdog:x:0:' ;;
  *) exit 2 ;;
esac
GETENT
cat > "$MOCK_BIN/groupadd" <<'GROUPADD'
#!/usr/bin/env bash
touch "$MOCK_STATE/group"
GROUPADD
cat > "$MOCK_BIN/useradd" <<'USERADD'
#!/usr/bin/env bash
touch "$MOCK_STATE/user"
USERADD
cat > "$MOCK_BIN/usermod" <<'USERMOD'
#!/usr/bin/env bash
exit 0
USERMOD
cat > "$MOCK_BIN/id" <<'ID'
#!/usr/bin/env bash
if [[ "$#" -eq 1 && "$1" == "-u" ]]; then echo 0; exit 0; fi
if [[ "$1" == "-u" && "$2" == "docker-watchdog-container" ]]; then echo 10001; exit 0; fi
if [[ "$1" == "-g" && "$2" == "docker-watchdog-container" ]]; then echo 10001; exit 0; fi
if [[ "$1" == "-nG" && "$2" == "docker-watchdog-container" ]]; then echo "docker-watchdog-container docker-watchdog"; exit 0; fi
if [[ "$#" -eq 1 && "$1" == "docker-watchdog-container" ]]; then [[ -f "$MOCK_STATE/user" ]]; exit; fi
exit 1
ID
cat > "$MOCK_BIN/install" <<'INSTALL'
#!/usr/bin/env bash
args=()
while (($#)); do
  case "$1" in -o|-g) shift 2 ;; *) args+=("$1"); shift ;; esac
done
exec /usr/bin/install "${args[@]}"
INSTALL
cat > "$MOCK_BIN/chown" <<'CHOWN'
#!/usr/bin/env bash
exit 0
CHOWN
cat > "$MOCK_BIN/systemctl" <<'SYSTEMCTL'
#!/usr/bin/env bash
case "$1" in
  daemon-reload|is-active) exit 0 ;;
  enable)
    python3 - "$RUNTIME_DIR/broker.sock" <<'PY'
import os, socket, sys
p=sys.argv[1]
os.makedirs(os.path.dirname(p), exist_ok=True)
try: os.unlink(p)
except FileNotFoundError: pass
s=socket.socket(socket.AF_UNIX); s.bind(p); s.close(); os.chmod(p, 0o660)
PY
    exit 0 ;;
  *) exit 0 ;;
esac
SYSTEMCTL
cat > "$MOCK_BIN/docker" <<'DOCKER'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_DOCKER_LOG"
if [[ "$1" == compose && "$2" == version ]]; then exit 0; fi
if [[ "$1" == info ]]; then exit 0; fi
if [[ "$1" == compose && "$*" == *"ps --status running -q"* ]]; then echo mock-container-id; fi
exit 0
DOCKER
chmod 0755 "$MOCK_BIN/"*
export PATH="$MOCK_BIN:$PATH"
run_mock_setup() { bash "$ROOT/docker-setup.sh"; }
run_mock_setup > "$MOCK_ROOT/first.log" 2>&1 || { cat "$MOCK_ROOT/first.log" >&2; fail "isolated Docker setup failed"; }
[[ -f "$INSTALL_ROOT/.docker-watchdog-docker-install" ]] || fail "Docker ownership marker missing"
[[ -f "$INSTALL_ROOT/.env" && -f "$INSTALL_ROOT/.container.env" ]] || fail "Docker configuration missing"
[[ -f "$BROKER_DIR/.docker-watchdog-broker" && -f "$BROKER_DIR/broker.py" ]] || fail "broker artifacts missing"
[[ -f "$UNIT_DIR/docker-watchdog-broker.service" && -S "$RUNTIME_DIR/broker.sock" ]] || fail "broker service/socket missing"
grep -q 'compose .* build' "$MOCK_DOCKER_LOG" || fail "image build was not requested"
grep -q 'compose .* up -d --no-build' "$MOCK_DOCKER_LOG" || fail "Compose deployment was not started"
printf 'PASS: isolated Docker setup creates broker, config and Compose deployment\n'
printf 'NTFY_TOKEN=keep-existing\n' > "$INSTALL_ROOT/.env"
printf 'WATCHDOG_CHECK_INTERVAL=120\n' >> "$INSTALL_ROOT/.container.env"
before="$(wc -l < "$MOCK_DOCKER_LOG")"
run_mock_setup > "$MOCK_ROOT/second.log" 2>&1 || { cat "$MOCK_ROOT/second.log" >&2; fail "Docker setup rerun failed"; }
grep -Fxq 'NTFY_TOKEN=keep-existing' "$INSTALL_ROOT/.env" || fail "rerun overwrote existing secrets"
grep -Fxq 'WATCHDOG_CHECK_INTERVAL=120' "$INSTALL_ROOT/.container.env" || fail "rerun overwrote Compose settings"
after="$(wc -l < "$MOCK_DOCKER_LOG")"
(( after > before )) || fail "rerun did not reconcile Compose"
printf 'PASS: isolated Docker setup rerun preserves configuration and reconciles Compose\n'
