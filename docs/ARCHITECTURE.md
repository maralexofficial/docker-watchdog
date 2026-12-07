# Shared architecture — Docker Watchdog

**Status:** Approved design baseline for P2  
**Scope:** Existing system/npm runtime and the planned container image  
**Implementation phases:** P3 (image/runtime packaging), P4 (persistent data and upgrade behavior)  
**Security baseline:** P1 restricted host broker

## 1. Architecture goals

1. Keep one monitoring and recovery implementation across system, npm and container deployments.
2. Keep the Docker Engine API outside the Watchdog runtime.
3. Make the host broker the only component with Docker socket access.
4. Separate immutable application code, configuration/secrets, mutable state and logs.
5. Make upgrades replace application code without deleting configuration or operational history.
6. Keep notification delivery and event rendering consistent across deployment modes.
7. Make failure behavior explicit: no broker means no Docker inspection or recovery; it must never fall back to direct Docker access.

## 2. Logical components

```text
                 Host operating system
+-----------------------------------------------------------+
|                                                           |
|  Docker Engine                                            |
|       ^                                                   |
|       | Docker Engine API over /var/run/docker.sock       |
|       |                                                   |
|  +----+-------------------------------+                   |
|  | Restricted host broker (root)     |                   |
|  | - list_monitored                  |                   |
|  | - inspect                         |                   |
|  | - restart with live-label check   |                   |
|  | - SO_PEERCRED client validation   |                   |
|  +----------------+------------------+                   |
|                   | /run/docker-watchdog/broker.sock     |
|                   | bounded JSON protocol               |
|  +----------------v------------------+                   |
|  | Watchdog runtime                  |                   |
|  | system / npm / container image    |                   |
|  | - discovery and health evaluation|                   |
|  | - bounded recovery policy         |                   |
|  | - Watchtower coordination         |                   |
|  | - event templates and reporting   |                   |
|  +------+--------------------+-------+                   |
|         |                    |                           |
|         v                    v                           |
|  Persistent data        ntfy / SMTP                       |
|  state, journals,       outbound only                     |
|  logs, maintenance                                       |
+-----------------------------------------------------------+
```

The diagram is logical. In system and npm installations, the runtime and broker are separate host processes. In the future container deployment, the runtime is in a container and the broker remains a host service.

## 3. Component responsibilities

### 3.1 Watchdog runtime

Owns:
- monitoring cycle and container state interpretation;
- transition detection and recovery policy;
- retry limits and cooldowns;
- Watchtower maintenance-marker interpretation;
- event rendering, monitoring log, ntfy/SMTP delivery and daily reports;
- persisted Watchdog state and event history.

Must not:
- open, mount or receive `/var/run/docker.sock`;
- invoke the Docker CLI or arbitrary Docker Engine endpoints;
- decide that a restart is authorized based only on cached/client-side labels;
- run as root in the container deployment;
- silently bypass a missing or denied broker.

### 3.2 Restricted host broker

Owns:
- the only Docker Engine socket access for Docker Watchdog;
- peer-credential authorization;
- strict request framing, schemas, size limits and timeouts;
- container discovery and restricted inspection;
- re-reading live labels immediately before every restart;
- rejecting all actions outside the P1 allowlist.

The broker remains host-managed and independently upgraded. The application image must not contain a second broker or Docker socket fallback.

### 3.3 Notification transports

The runtime owns message composition and calls the existing ntfy/SMTP adapters. Network access is outbound only and is enabled/configured explicitly. Secrets remain in the deployment's protected configuration source and must not be baked into the image, image labels, build arguments or source repository.

### 3.4 Persistent data

Persistent data is divided into independently managed classes:

| Data class | Examples | Upgrade behavior |
|---|---|---|
| Configuration | `.env`, notification credentials, labels and policy | Preserve; never replace automatically |
| Operational state | per-container state, retry counters, locks | Preserve across image updates |
| Event history | daily journals and report metadata | Preserve according to retention policy |
| Logs | technical and monitoring logs | Preserve and rotate independently |
| Maintenance coordination | Watchtower pre/post-update markers | Shared with trusted hook participants; retain current expiry/validation rules |

Application code and Python/Bash dependencies are immutable image content. They are not written into persistent volumes at runtime.

## 4. Deployment profiles

### 4.1 System installation (existing)

- Application files: `/opt/docker-watchdog`
- Configuration: `/opt/docker-watchdog/.env`
- State: project-local `var/`
- Logs: project-local `log/`
- Runtime: unprivileged `docker-watchdog` account
- Broker: root-owned systemd service
- Scheduler: systemd timer or cron, never both

The system installer must preserve the existing P1 boundary. It must not add the runtime account to the Docker group or change Docker socket permissions.

### 4.2 Global npm CLI distribution

- Application entry point: global npm package
- Production project/configuration root: shared `/opt/docker-watchdog` (same as system installer)
- State/logs: `/opt/docker-watchdog/var/` and `/opt/docker-watchdog/log/`
- Runtime identity: dedicated `docker-watchdog` account created by the system installer
- Broker: root-owned systemd service at `/usr/libexec/docker-watchdog/broker.py`
- Broker socket: `/run/docker-watchdog/broker.sock`
- Scheduler: configured by the system installer, not by npm

The npm package is a CLI distribution only. It must not create a parallel per-user production data root. When the system ownership marker exists, the npm launcher delegates to the system-owned runtime. npm install/update must never execute privileged setup automatically. See [PATHS.md](PATHS.md) for the authoritative path contract.

### 4.3 Container image (target for P3)

The container is an application runtime only. It is not a Docker-in-Docker deployment.

Host responsibilities:
- run Docker Engine and the restricted broker;
- create and own the broker socket and authorized client identity;
- provide persistent host directories/volumes;
- provide protected configuration;
- control container lifecycle and image upgrades.

Container responsibilities:
- run the Watchdog runtime as a non-root UID/GID;
- connect only to the mounted broker socket;
- write only to explicitly mounted state/log/maintenance paths;
- send outbound notification traffic when configured.

Required constraints:
- no `/var/run/docker.sock` mount;
- no `privileged: true`, Docker group, `CAP_SYS_ADMIN`, host PID or host network;
- no Docker CLI or Docker daemon inside the image;
- no runtime package installation or mutable application-code directory;
- no embedded credentials;
- read-only root filesystem where practical, with explicit writable mounts and `/tmp` tmpfs;
- stop handling must be graceful and the monitoring cycle must not overlap itself.

The broker authorizes the container process by its host-visible UID via `SO_PEERCRED`. The image's configured UID and the broker's authorized UID must therefore be provisioned as a matching pair. A container UID/GID is not assumed to map identically under every user-namespace configuration; P3 must either reject unsupported mappings clearly or implement and test the supported mapping model.

The broker socket is mounted as a dedicated endpoint, not as the Docker socket or the whole host runtime tree. The final bind-mount mode and SELinux/AppArmor behavior must be validated on a real Linux Docker host in P3; a read-only mount must not be assumed to work without testing Unix-socket connect semantics.

### 4.4 Target container filesystem layout

The image will use a stable application root (planned: `/opt/docker-watchdog`). The following paths are mount points, not image build output:

| Container path | Purpose | Access |
|---|---|---|
| `/opt/docker-watchdog/.env` | Runtime configuration and secrets | Read-only |
| `/run/docker-watchdog/broker.sock` | Host broker endpoint | Connect only; no replacement |
| `/opt/docker-watchdog/var/` | State, journals, lock and maintenance coordination | Read/write, scoped |
| `/opt/docker-watchdog/log/` | Application and monitoring logs | Read/write |

Host source paths, ownership and UID/GID must be documented in the Compose example. Do not mount the entire Docker socket directory or broad host paths when a narrower mount is sufficient.

## 5. Runtime lifecycle and scheduling

The current CLI `check` command is a one-shot monitoring cycle. The container profile requires a small lifecycle runner (P3) that:
- starts one check immediately or after a documented startup delay;
- invokes one check per configured interval (default target: 60 seconds);
- prevents overlapping cycles;
- handles SIGTERM/SIGINT and exits cleanly;
- records failures through the technical log and continues only according to a bounded retry policy;
- does not implement a second independent recovery engine.

The canonical host profile uses the systemd timer or cron configured by the system installer, including when the global npm CLI is used as its command entry point. A standalone npm-only profile has no privileged scheduler and must use an external scheduler or manual checks. Scheduling must not be duplicated.

## 6. Interfaces and configuration ownership

- The broker protocol remains the narrow JSON-over-Unix-socket interface defined in P1.
- The existing `WATCHDOG_BROKER_SOCKET` setting selects the broker endpoint; it does not grant Docker API access.
- `WATCHDOG_LABEL` and `WATCHDOG_RESTART_LABEL` are broker policy inputs and must be configured consistently on both sides.
- The runtime configuration schema remains the single source of truth across deployment profiles.
- Deployment-specific values (UID/GID, socket path, data mounts and check interval) are supplied at runtime, never compiled into application logic.
- The container image version and application `VERSION` must match; image tags are immutable release identifiers in production, not floating `latest`.

## 7. Failure and recovery semantics

| Condition | Required behavior |
|---|---|
| Broker socket absent | Report broker unavailable; do not inspect or restart |
| Peer UID rejected | Fail closed; log authorization failure without leaking secrets |
| Broker timeout/protocol error | Treat container state as unknown; never infer down and restart |
| Container not enabled | Exclude it from monitoring |
| Restart label not true | Monitor and notify, but do not restart |
| State/log volume unavailable | Fail visibly; do not silently write state into the image layer |
| Notification provider unavailable | Record delivery failure; preserve report retry semantics |
| SIGTERM during wait | Stop cleanly; do not start another cycle |

## 8. Security and operational invariants

These invariants apply to every deployment profile:

1. No Watchdog runtime has Docker socket access.
2. Only the host broker accesses the Docker Engine API.
3. Restart authorization is checked against live labels by the broker immediately before the action.
4. The broker exposes no arbitrary Docker API proxy.
5. Configuration secrets are not part of the image.
6. Mutable state and logs are outside the application image.
7. Updates preserve configuration and persistent operational data.
8. Missing dependencies or security checks fail closed.
9. Monitoring event messages remain identical across local monitoring log, ntfy and SMTP.
10. Every container-specific event includes the Docker container name.

## 9. Phase boundaries and acceptance criteria

### P2 — Architecture (this document)

- [x] Define common components and responsibilities.
- [x] Define trust boundaries and deployment profiles.
- [x] Define target container filesystem and mount contract.
- [x] Define runtime lifecycle, scheduling and failure semantics.
- [x] Define persistent data classes and upgrade invariants.
- [x] Record unresolved host-specific validation requirements.

### P3 — Docker image

- [x] Build a non-root runtime image from the version-controlled source tree.
- [x] Include only required runtime dependencies; no Docker daemon/CLI.
- [x] Add a graceful one-shot-cycle runner with non-overlapping interval scheduling.
- [x] Provide Compose example with narrowly scoped mounts and no Docker socket.
- [x] Test UID/peer-credential matching and broker socket connectivity on Linux CI.
- [x] Test read-only root filesystem and writable mount boundaries in Linux CI.
- [x] Keep image build and package version aligned without releasing until authorized.

The Dockerfile pins the Debian 13 slim multi-architecture base-image index digest and a dated Debian package snapshot. This makes the dependency inputs repeatable; CI verifies buildability and runtime properties, not byte-identical image digests across independent builders.

P3 implementation and CI acceptance are complete; target-host deployment validation remains an explicit operational step. See [P3 completion report](P3-COMPLETION.md).

### P4 — Persistence

- Define host paths/volume names, ownership and backup/restore.
- Persist state, journals, report metadata and logs outside the image.
- Preserve configuration and data across container recreation and upgrades.
- Test empty-volume initialization, existing-volume upgrades and rollback.
- Test retention and permissions without deleting unrelated host data.

See [P4 persistence implementation and operations](PERSISTENCE.md) for the canonical mount contract, fail-closed startup validation, backup/restore procedure and acceptance matrix. P4 implementation and CI acceptance are complete; target-host deployment remains a separate operational approval.

### Explicitly deferred

No Docker image, Compose deployment, data migration, server installation, release, version bump, tag or npm publication is part of P2. These belong to their approved later phases.
