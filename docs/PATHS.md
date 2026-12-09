# Canonical paths and migration contract

**Status:** Authoritative operational path reference for Docker Watchdog 1.x  
**Applies to:** System installation, npm global installation, Docker container installation and development checkout.

This document is the source of truth for path semantics. If an older paragraph elsewhere in the repository describes a separate per-user npm data directory or a different production host root, that paragraph is obsolete and must be corrected before the next release.

## 1. Host installation: one canonical root

The system and npm installation methods share one production project root:

`/opt/docker-watchdog`. The Docker container installation uses a separate host root at `/opt/docker-watchdog-container`. Choose exactly one deployment method per host; the restricted broker currently authorizes one client UID, plus root for administrative CLI use.

The global npm package is only an alternative CLI distribution. It must not create a second production project tree under a user's home directory. The npm launcher defaults to `/opt/docker-watchdog`; when the system installation ownership marker exists, it delegates to that system-owned runtime.

| Resource | Canonical path | Owner / mode intent |
|---|---|---|
| Project root | `/opt/docker-watchdog` | system-managed |
| Configuration | `/opt/docker-watchdog/.env` | secret-bearing; private |
| Example configuration | `/opt/docker-watchdog/.env.example` | root-managed template |
| Application code | `/opt/docker-watchdog/{bootstrap,src,scripts}` | system-managed |
| Technical log | `/opt/docker-watchdog/log/watchdog.log` | runtime writable |
| Monitoring log | `/opt/docker-watchdog/log/monitoring.log` | runtime writable |
| State and event journals | `/opt/docker-watchdog/var/states/` | runtime writable |
| Maintenance markers | `/opt/docker-watchdog/var/maintenance/` | shared only with trusted hook containers |
| Check lock | `/opt/docker-watchdog/var/watchdog.lock` | runtime writable |
| CLI | `/usr/local/bin/docker-watchdog` | symlink to project entry point |
| Uninstaller | `/usr/local/bin/docker-watchdog-uninstall` | symlink to project uninstaller |
| Broker program | `/usr/libexec/docker-watchdog/broker.py` | root-owned executable |
| Broker ownership marker | `/usr/libexec/docker-watchdog/.docker-watchdog-broker` | root-owned, mode 0600 |
| Broker socket | `/run/docker-watchdog/broker.sock` | volatile runtime socket |
| Broker unit | `/etc/systemd/system/docker-watchdog-broker.service` | systemd |
| Watchdog service/timer | `/etc/systemd/system/docker-watchdog.service`, `docker-watchdog.timer` | systemd |
| Cron schedule | `/etc/cron.d/docker-watchdog` | used only when cron selected |

The broker alone accesses the Docker Engine socket at `/var/run/docker.sock`. The Watchdog runtime communicates with the broker over the Unix socket at `/run/docker-watchdog/broker.sock`; it must never fall back to direct Docker socket access.

## 2. System and npm installation

The system installer and npm global installation are two supported installation methods for the same host runtime. The npm package's privileged `postinstall` invokes the canonical `install.sh`; it creates the same `/opt/docker-watchdog` root, broker, runtime account, CLI and scheduler.

Install either:

```bash
curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/install.sh | sudo bash
```

or:

```bash
sudo npm install --global @maralexofficial/docker-watchdog
```

Do not install both methods independently on one host. Both share the same common uninstaller: `sudo docker-watchdog-uninstall`.

Update an existing system/npm installation with `update.sh`, not by re-running `install.sh`:

```bash
curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/update.sh | sudo bash
```

`update.sh` backs up `.env`, `VERSION` and the previous program files under `/opt/docker-watchdog/backup/<timestamp>/`, leaves `.env` and the scheduler untouched, restarts the restricted broker explicitly and verifies the update with a real `docker-watchdog check`. Re-running `install.sh` on an existing installation is refused.

The npm package must not create a second production project tree under a user's home directory. Do not use `~/.local/share/docker-watchdog`, `$XDG_DATA_HOME/docker-watchdog` or a custom `DOCKER_WATCHDOG_HOME` as a parallel production data root.

## 3. Docker container installation

The Docker setup assistant installs the dedicated container host account, shared restricted broker, Compose deployment and application container. Its default host root is `/opt/docker-watchdog-container`; the container-internal project root remains `/opt/docker-watchdog` inside the container mount namespace. The host broker socket is `/run/docker-watchdog/broker.sock`. Remove this deployment with `sudo docker-watchdog-container-uninstall`. See [CONTAINER.md](CONTAINER.md) for the complete workflow.

## 4. Development checkout

When running directly from a source checkout, the launcher resolves the project root from its own checkout location (or the explicit test/development override supported by the launcher). The development `.env`, logs and state are local to that checkout unless explicitly redirected.

Do not run a development checkout against production state while a system service is active. Use isolated temporary directories in tests.

## 5. Container deployment namespace

The container image uses `/opt/docker-watchdog` as its **container-internal** project/data root. This is not a second host root: it is a path inside the container mount namespace.

The Compose deployment mounts persistent host data into:
- `/opt/docker-watchdog/.env`
- `/opt/docker-watchdog/var`
- `/opt/docker-watchdog/log`

The host broker socket is bind-mounted at `/run/docker-watchdog/broker.sock`. The container runtime remains non-root and is authorized by the host broker using peer credentials. See [CONTAINER.md](CONTAINER.md).

## 6. Runtime path resolution

- `WATCHDOG_ROOT` identifies the application/configuration root.
- `WATCHDOG_DATA_DIR` is the base for relative state, lock, maintenance and log paths. In the canonical host install it resolves to `/opt/docker-watchdog`.
- `WATCHDOG_STATE_DIR` defaults to `$WATCHDOG_DATA_DIR/var/states`.
- `WATCHDOG_MAINTENANCE_DIR` defaults to `$WATCHDOG_DATA_DIR/var/maintenance`.
- `WATCHDOG_LOCK_FILE` defaults to `$WATCHDOG_DATA_DIR/var/watchdog.lock`.
- `WATCHDOG_LOG_FILE` defaults to `$WATCHDOG_DATA_DIR/log/watchdog.log`.
- `MONITORING_LOG_FILE` defaults to `$WATCHDOG_DATA_DIR/log/monitoring.log`.
- `WATCHDOG_BROKER_SOCKET` defaults to `/run/docker-watchdog/broker.sock`.

Relative configurable paths are resolved against `WATCHDOG_DATA_DIR`, never the current working directory. Explicit custom file paths remain configuration overrides, not a change to the installer's canonical project root.

## 7. Installer overrides

The installer exposes path variables for isolated tests (for example `DOCKER_WATCHDOG_INSTALL_DIR`, `DOCKER_WATCHDOG_BIN_DIR`, `DOCKER_WATCHDOG_SYSTEMD_DIR` and `DOCKER_WATCHDOG_CRON_FILE`). Production mode validates and enforces the canonical system locations. Do not use test overrides for a production deployment.

## 8. Existing installations and migration

Changing documentation or package defaults does not migrate files on a host. An existing installation under `/root/.local/share/docker-watchdog` or another legacy location must be treated as a separate migration task.

Before migration:
1. Inspect the active service and timer definitions.
2. Identify the actual runtime user and broker-authorized client UID.
3. Back up the entire existing project/data root, including `.env`, logs, state, maintenance markers and lock metadata.
4. Verify free disk space and ownership/permissions.
5. Prepare the canonical root without deleting or overwriting the old root.
6. Validate CLI, broker peer UID, socket permissions and scheduler with the old installation still recoverable.
7. Switch the scheduler only after the new installation passes checks.
8. Keep the old root and backup until the new service has completed successful monitoring cycles.

Never copy or display secret contents in diagnostic output. Never remove the old data root as part of an automatic upgrade. Production migration requires explicit operator approval and a separately reviewed procedure.

## 9. Quick path verification

Read-only host checks:

```bash
printf '%s\n' '=== Project root ==='
stat -c '%A %U:%G %n' /opt/docker-watchdog 2>/dev/null || true
printf '%s\n' '=== Configuration metadata (never print contents) ==='
stat -c '%A %U:%G %n' /opt/docker-watchdog/.env 2>/dev/null || true
printf '%s\n' '=== CLI ==='
readlink -f /usr/local/bin/docker-watchdog 2>/dev/null || true
printf '%s\n' '=== Broker ==='
stat -c '%A %U:%G %n' /usr/libexec/docker-watchdog/broker.py 2>/dev/null || true
stat -c '%A %U:%G %n' /run/docker-watchdog/broker.sock 2>/dev/null || true
printf '%s\n' '=== systemd units ==='
systemctl cat docker-watchdog.service docker-watchdog.timer docker-watchdog-broker.service 2>/dev/null || true
```

This checks metadata and unit definitions only; it does not alter services or disclose `.env` values.

## 10. Related references

- [README installation overview](../README.md#canonical-installation-paths)
- [Configuration reference](CONFIGURATION.md)
- [Shared architecture](ARCHITECTURE.md)
- [Persistence and backup/restore](PERSISTENCE.md)
- [Container deployment](CONTAINER.md)
- [Security architecture](SECURITY-ARCHITECTURE.md)
