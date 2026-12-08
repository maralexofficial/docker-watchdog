#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

# npm CLI must not create a second per-user runtime when no canonical install exists.
missing_root="$TEMP_DIR/missing/docker-watchdog"
if output="$(DOCKER_WATCHDOG_INSTALL_DIR="$missing_root" node "$ROOT/bin/docker-watchdog.js" status 2>&1)"; then
  printf 'FAIL: npm CLI succeeded without a canonical system installation\n' >&2
  exit 1
fi
[[ "$output" == *"system installation not found"* ]] || {
  printf 'FAIL: npm CLI returned an unexpected missing-installation error: %s\n' "$output" >&2
  exit 1
}
[[ ! -e "$missing_root" ]] || {
  printf 'FAIL: npm CLI created a per-user runtime directory\n' >&2
  exit 1
}
printf 'PASS: npm CLI refuses to create a competing per-user runtime\n'

# A valid canonical marker delegates every command to the system runtime.
system_root="$TEMP_DIR/system/docker-watchdog"
mkdir -p "$system_root"
printf 'docker-watchdog:system:v1\nsource=npm\n' > "$system_root/.docker-watchdog-install"
cat > "$system_root/docker-watchdog" <<'ENTRYPOINT'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$WATCHDOG_DATA_DIR" == "$PWD" ]] || exit 91
printf 'SYSTEM_RUNTIME:%s\n' "$*"
ENTRYPOINT
chmod 0755 "$system_root/docker-watchdog"
output="$(DOCKER_WATCHDOG_INSTALL_DIR="$system_root" node "$ROOT/bin/docker-watchdog.js" status)"
[[ "$output" == "SYSTEM_RUNTIME:status" ]] || {
  printf 'FAIL: npm CLI did not delegate to canonical runtime: %s\n' "$output" >&2
  exit 1
}
printf 'PASS: npm CLI delegates to the canonical system runtime\n'

# Invalid markers and symlinked entrypoints must be rejected.
printf 'untrusted\n' > "$system_root/.docker-watchdog-install"
if DOCKER_WATCHDOG_INSTALL_DIR="$system_root" node "$ROOT/bin/docker-watchdog.js" status >"$TEMP_DIR/invalid-marker.log" 2>&1; then
  printf 'FAIL: npm CLI accepted an invalid installation marker\n' >&2
  exit 1
fi
grep -Fq 'invalid system installation ownership marker' "$TEMP_DIR/invalid-marker.log"
printf 'PASS: npm CLI rejects invalid ownership markers\n'

printf 'docker-watchdog:system:v1\n' > "$system_root/.docker-watchdog-install"
mv "$system_root/docker-watchdog" "$system_root/docker-watchdog.real"
ln -s "$system_root/docker-watchdog.real" "$system_root/docker-watchdog"
if DOCKER_WATCHDOG_INSTALL_DIR="$system_root" node "$ROOT/bin/docker-watchdog.js" status >"$TEMP_DIR/symlink-entry.log" 2>&1; then
  printf 'FAIL: npm CLI accepted a symlinked runtime entrypoint\n' >&2
  exit 1
fi
grep -Fq 'entrypoint is missing or unsafe' "$TEMP_DIR/symlink-entry.log"
printf 'PASS: npm CLI rejects symlinked runtime entrypoints\n'
