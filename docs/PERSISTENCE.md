# P4 — Persistence

**Phase:** P4 — Persistence  
**Status:** P4 implementation and CI acceptance passed. Live target-host validation remains separate.  
**Baseline:** Approved shared architecture in `docs/ARCHITECTURE.md` and the P3 container mount contract.

## 1. Scope

P4 defines how Docker Watchdog's mutable operational data survives container recreation, image upgrades and rollback. It covers host paths, mount points, ownership, initialization, backup/restore, retention and permissions.

P4 does not move application code into persistent storage. The image remains immutable; only explicitly declared data paths are writable.

## 2. Canonical container data contract

The Compose profile uses these host sources (configurable in `.container.env`) and fixed in-container targets:

| Host source | Container target | Access | Contents |
|---|---|---|---|
| `./.env` | `/opt/docker-watchdog/.env` | Read-only | Runtime configuration and secrets |
| `./var/` | `/opt/docker-watchdog/var/` | Read/write | State, report journals, lock and maintenance markers |
| `./log/` | `/opt/docker-watchdog/log/` | Read/write | Technical and monitoring logs |
| `/run/docker-watchdog/broker.sock` | Same path | Connect only | Host broker endpoint; not persistent data |

The Compose profile sets `create_host_path: false` for every bind mount. Missing host sources therefore fail container creation rather than being silently created as directories.

The container entrypoint also enables `WATCHDOG_REQUIRE_PERSISTENT_MOUNTS=true`. Before the first monitoring cycle, `docker/persistence-check.py` verifies that the configuration file and both data directories are actual mount points in `/proc/self/mountinfo`. It rejects symlinks, requires readable configuration and writable log storage, and initializes only `var/states/` and `var/maintenance/` with mode `0700`. It never falls back to the image layer.

## 3. Host directory preparation and ownership

Prepare the project root on the host before starting Compose:

```bash
install -d -m 0700 ./var ./log
install -m 0600 /path/to/your/protected/.env ./.env
```

The runtime identity defaults to UID/GID `10001:10001`. The host must make `var/` and `log/` writable by that numeric identity; do not use world-writable permissions. For a dedicated host directory, set ownership deliberately:

```bash
sudo chown -R 10001:10001 ./var ./log
sudo chmod 0750 ./log
sudo chmod 0700 ./var
```

If a different UID/GID is selected, keep the host ownership, image build arguments, Compose identity and broker-authorized UID consistent. The profile uses `userns_mode: host` for the broker's `SO_PEERCRED` identity; rootless Docker and daemon user-namespace remapping are outside this profile.

The runtime creates `var/states/` and `var/maintenance/` as private directories. State files are mode `0600`; log files are mode `0640`. The lock file is ephemeral process coordination and is not backup data.

## 4. Data inventory and upgrade behavior

| Data class | Path | Contents | Upgrade behavior |
|---|---|---|---|
| Configuration | `.env` | Labels, policies and notification credentials | Preserve; never replace automatically |
| Operational state | `var/states/` | Per-container state, retry counters/cooldowns and outage/maintenance timestamps | Preserve |
| Daily event history | `var/states/reports/YYYY-MM-DD.tsv` | Down/recovery/restart/maintenance events and durations | Preserve subject to retention |
| Report metadata | State key `daily-report` | Last successfully reported day | Preserve; failed delivery remains eligible for retry |
| Watchtower coordination | `var/maintenance/` | Per-container maintenance markers shared with trusted hooks | Preserve and share with the same trusted participants |
| Process coordination | `var/watchdog.lock` | Prevents overlapping monitoring cycles | Do not restore |
| Technical log | `log/watchdog.log` and rotations | Diagnostics | Preserve and rotate independently |
| Monitoring log | `log/monitoring.log` and rotations | Rendered monitoring events also delivered to ntfy/SMTP | Preserve and rotate independently |

The existing daily journal retention remains 90 days by default. Cleanup applies only to correctly named `20??-??-??.tsv` files below the report directory. It does not recursively remove arbitrary files or directories.

## 5. Backup, verification and restore

The host-side utility `scripts/persistence.py` uses Python's standard library. Run it from a trusted checkout on the host; it is not part of the unprivileged container runtime.

### Create a backup

Stop the container or wait until no monitoring cycle is active. The utility additionally attempts a non-blocking exclusive `flock` on `var/watchdog.lock` and refuses to back up while the Watchdog holds the lock.

```bash
python3 scripts/persistence.py backup \
  --root /opt/docker-watchdog-data \
  --output /secure-backups/docker-watchdog-$(date +%F-%H%M%S).tar.gz
```

The archive contains `.env`, `var/` and `log/`, including report journals, state files, maintenance markers and rotated logs. It excludes `var/watchdog.lock`. A JSON manifest records the archive format, creation time, application version and SHA-256 digest for every archived regular file. The archive is created atomically and set to mode `0600`; an existing output file is never overwritten.

**Confidentiality:** the archive is not encrypted. It contains `.env` and notification credentials, so store it only in access-controlled backup storage and encrypt it at rest or before off-host transfer. The utility never prints configuration values or includes secrets in the manifest.

### Verify a backup

```bash
python3 scripts/persistence.py verify --archive /secure-backups/docker-watchdog-backup.tar.gz
```

Verification checks the manifest, archive paths and file checksums. Absolute paths, traversal entries, duplicate paths, links and special files are rejected.

### Restore

Stop the container first. Restore only into a new, existing, empty directory. The utility refuses to merge into or overwrite existing data:

```bash
install -d -m 0700 /opt/docker-watchdog-restore
python3 scripts/persistence.py restore \
  --archive /secure-backups/docker-watchdog-backup.tar.gz \
  --target /opt/docker-watchdog-restore
```

The process lock is not restored. The restored files are owned by the account running the restore command; apply the deployment's numeric UID/GID ownership before activation. For the default container identity:

```bash
sudo chown -R 10001:10001 /opt/docker-watchdog-restore/var /opt/docker-watchdog-restore/log
sudo chown 10001:10001 /opt/docker-watchdog-restore/.env
sudo chmod 0600 /opt/docker-watchdog-restore/.env
sudo chmod 0700 /opt/docker-watchdog-restore/var
sudo chmod 0750 /opt/docker-watchdog-restore/log
```

Review the restored files and mount the restored paths only after validation. Keep the original data directory untouched until the restored deployment has passed its read-only/status checks.

## 6. Failure behavior

| Condition | Required behavior |
|---|---|
| Missing `.env`, `var/` or `log/` mount | Container startup fails before monitoring |
| Mount target is a symlink or wrong file type | Fail closed |
| State/maintenance directory is a symlink | Fail closed; do not follow it |
| State/log mount is read-only or not writable | Startup/check fails visibly; no image-layer fallback |
| Filesystem is full | Write/rotation errors are surfaced; no false success |
| Backup while monitoring lock is held | Backup is refused |
| Backup contains links or special files | Backup is refused |
| Archive checksum or path validation fails | Verification/restore is refused |
| Restore target is non-empty | Restore is refused; existing content is untouched |
| Image rollback | Persistent host paths remain unchanged; image compatibility is an operator responsibility |
| Maintenance coordination | Watchtower hook and Watchdog must use the same persistent `var/maintenance/` path |

## 7. P4 acceptance matrix

| Scenario | Required result | Current status |
|---|---|---|
| Empty persistent directories | Required subdirectories initialized with correct ownership/modes | Implemented; automated test |
| Existing data, container recreation | State, journals, metadata and logs remain intact | CI passed |
| Image upgrade with existing data | No data loss; previous state remains readable | CI passed using an upgraded image tag with the same built image |
| Rollback to previous image | Data remains available; compatibility behavior is explicit | CI passed using the original image tag after the upgrade-tag run |
| Missing persistent mount | Clear failure; no silent image-layer fallback | Implemented; automated test |
| Wrong owner/mode or symlink | Safe refusal or narrowly scoped initialization | Symlink rejection tested; wrong-owner host test pending |
| Full/read-only filesystem | Explicit error; no false success or destructive cleanup | Write failure behavior exists; container test pending |
| Journal retention | Only expired, correctly named journal files are removed | Existing behavior; boundary test pending |
| Backup and restore | Checksums, empty-target restore, permissions and report retry state preserved | CI passed; report/state files restored in integration test |
| Maintenance coordination | Trusted Watchtower hook and Watchdog share persistent marker path | Mount contract documented; target-host test pending |
| Unrelated host data | Never changed or removed | CI passed; non-empty target is rejected without modifying its content |

## 8. Phase boundary

P4 changes the container persistence contract and adds an explicit host backup/restore utility. It does not deploy the container, migrate production data, alter the npm installation, change the production scheduler, install the broker on the target server, change the application version, create a tag or publish to npm.

Target-host deployment and real host UID/GID/SELinux/AppArmor validation remain separate operational work and require their own explicit approval.
