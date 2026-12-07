# P4 — Persistence inventory and design baseline

**Phase:** P4 — Persistence  
**Status:** Inventory and design preparation; runtime implementation and acceptance tests are pending the P3 container image.  
**Baseline:** Approved shared architecture in `docs/ARCHITECTURE.md`.

## 1. Scope

P4 defines how Docker Watchdog's mutable operational data survives container recreation, image upgrades and rollback. It covers host paths, volume/bind-mount layout, ownership, initialization, backup/restore, retention and permissions.

P4 does not move application code into persistent storage. The image remains immutable; only explicitly declared data paths are writable.

## 2. Existing persistence inventory

The current system and npm profiles already keep mutable data outside packaged application code:

| Data class | Current location | Contents | Current behavior |
|---|---|---|---|
| Configuration | Project root ` .env` (without the leading display space) | Labels, policies and notification credentials | Separate from package code; npm schema migration preserves existing values and writes a private backup before migration |
| Operational state | `var/states/` (configurable via `WATCHDOG_STATE_DIR`) | Per-container state, restart counters/cooldowns and active outage/maintenance timestamps | Individual state files are written through a temporary file and rename; file mode is set to `0600` |
| Daily event history | `var/states/reports/YYYY-MM-DD.tsv` | Down/recovery/restart/maintenance events and durations | Append-based TSV journals; retention defaults to 90 days |
| Report metadata | State key `daily-report` under `WATCHDOG_STATE_DIR` | Last successfully reported day | Stored using the state-file mechanism; failed delivery remains eligible for retry |
| Watchtower coordination | `var/maintenance/` (configurable via `WATCHDOG_MAINTENANCE_DIR`) | Per-container maintenance markers shared with trusted Watchtower hooks | Markers have validation and expiry handling; this is a shared trust boundary |
| Process coordination | `var/watchdog.lock` (configurable via `WATCHDOG_LOCK_FILE`) | Prevents overlapping monitoring cycles | Runtime lock; not historical data |
| Technical log | `log/watchdog.log` (configurable) | Diagnostics | Independent size-based rotation and retention settings |
| Monitoring log | `log/monitoring.log` (configurable) | Rendered monitoring events also delivered to ntfy/SMTP | Independent size-based rotation and retention settings |

The exact paths are resolved relative to the project/data root unless an absolute path is configured. System installs use the project root under `/opt/docker-watchdog`; npm installs use the user's project root (default `~/.local/share/docker-watchdog`).

## 3. Existing behavior and gaps

### Already present

- State files are individually replaced through a temporary file and `mv`, avoiding partially written state values under normal same-filesystem operation.
- State files are created with mode `0600`.
- Daily report journals and report metadata live below the state directory.
- Daily journals have a 90-day retention policy and cleanup occurs after successful report delivery.
- Technical and monitoring logs have independent rotation and retention settings.
- Configuration, state, logs and maintenance markers are outside the npm package payload and outside the planned container image filesystem.

### P4 work still required

- Define the canonical host-side data directory layout and the corresponding container mount points.
- Define numeric UID/GID ownership and initialization behavior; do not assume container IDs map to host IDs under every Docker/user-namespace configuration.
- Define whether state, logs and maintenance coordination use separate bind mounts or one parent data mount with scoped subdirectories.
- Define backup consistency, backup contents, restore order and a documented recovery procedure.
- Define safe behavior when a required persistent mount is missing, read-only, full or has incorrect ownership. The runtime must not silently fall back to writing into the image layer.
- Test first boot with empty directories, recreation with existing data, upgrade with existing data and rollback to the previous image.
- Test retention boundaries, permissions, symlink/path safety and unrelated-host-data preservation.
- Verify that the Watchtower hook and Watchdog see the same maintenance-marker directory after recreation and upgrade.

There is currently no documented, built-in full backup/restore workflow for all of these data classes. The npm configuration migration backup is not a substitute for an operational data backup.

## 4. Target container data contract

The P2 architecture defines these in-container mount points:

| Container path | Purpose | Access |
|---|---|---|
| `/opt/docker-watchdog/.env` | Configuration and secrets | Read-only |
| `/opt/docker-watchdog/var/` | State, journals, lock and maintenance coordination | Read/write, scoped |
| `/opt/docker-watchdog/log/` | Technical and monitoring logs | Read/write |
| `/run/docker-watchdog/broker.sock` | Host broker endpoint | Connect to the socket only; never replace it |

The host-side source paths and numeric ownership remain to be finalized in P4. The broker socket is not part of the persistent data volume. It is a runtime endpoint supplied by the host broker.

### Proposed design constraints

1. Keep `.env` separate from mutable operational data and mount it read-only.
2. Keep state/journals, logs and maintenance markers outside the container writable layer.
3. Use explicit, narrow mounts; never mount the entire host Docker runtime directory.
4. Initialize only the expected directories and files. Refuse symlinks and unsafe pre-existing paths.
5. Apply least-privilege ownership and modes; do not solve permission issues with world-writable directories.
6. Treat a missing required mount as a visible startup/check failure, not as permission to create fallback state inside the image.
7. Back up state/journals, report metadata, logs and configuration according to an explicit operator-selected policy. Secrets must be protected in backup storage.
8. Restore into an empty or separately staged target, validate ownership and structure, then activate the deployment. Never overwrite unrelated host paths.

These are design constraints, not yet a finalized host directory naming decision.

## 5. Backup and restore design to complete

The P4 implementation must document and test:

- **Backup scope:** configuration, state files, daily journals, report metadata, maintenance markers and both logs. The process lock should not be restored as an active lock.
- **Consistency:** quiesce the one-shot runtime or acquire the same coordination lock before taking a filesystem snapshot; avoid copying a journal while it is being appended.
- **Metadata:** preserve file contents, modes, ownership mapping and timestamps where required. Record image/package version and configuration schema version with the backup manifest.
- **Secrets:** protect `.env` and any backup containing it; do not emit secrets in logs or manifests.
- **Restore:** stop the runtime, validate the backup, restore to the intended persistent directories, apply the documented UID/GID mapping, verify permissions, then run a read-only/status check before resuming the schedule.
- **Rollback:** reverting the image must not roll back or destroy the persistent data volume. Any future data schema migration must be backward-compatible or provide an explicit migration rollback strategy.

## 6. P4 acceptance matrix

| Scenario | Required result | Status |
|---|---|---|
| Empty persistent directories | Runtime initializes only required paths with correct ownership/modes | Pending P3 image |
| Existing data, container recreation | State, journals, report metadata and logs remain intact | Pending P3 image |
| Image upgrade with existing data | No data loss; runtime can read prior state | Pending P3 image |
| Rollback to previous image | Data remains available; compatibility behavior is explicit | Pending P3 image |
| Missing persistent mount | Clear failure; no silent image-layer fallback | Pending P3 image |
| Wrong owner/mode or symlink | Safe refusal or narrowly scoped repair according to the final policy | Pending design and tests |
| Full/read-only filesystem | Explicit error; no false success or destructive cleanup | Pending tests |
| Journal retention | Only expired, correctly named journal files are removed | Existing behavior; boundary tests required |
| Backup and restore | Restored data, permissions and report retry state match the backup | Pending implementation |
| Maintenance coordination | Trusted Watchtower hook and Watchdog share the same persistent marker path | Pending P3/P4 host test |
| Unrelated host data | Never changed or removed | Required regression test |

## 7. Phase dependency and boundary

P4 depends on the P3 container image because its principal acceptance criteria concern container mount behavior, recreation, upgrade and rollback. The current roadmap keeps P3 before P4.

This document completes the P4 inventory and design preparation only. It does not authorize or implement P3, create a Docker image, change a server deployment, migrate production data, change the application version, create a tag or publish to npm.

P4 runtime implementation and its acceptance matrix can proceed once the P3 image and its mount contract exist and the P3 phase has been explicitly approved.
