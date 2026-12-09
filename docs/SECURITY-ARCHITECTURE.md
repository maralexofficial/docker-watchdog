# Docker access security architecture

## Objective

The monitoring process must not receive direct access to the Docker Engine API. Docker operations are mediated by a small, separately managed broker that exposes only the operations required by Docker Watchdog.

This reduces the capabilities available to the monitoring runtime. It does **not** make the Docker daemon itself unprivileged: compromise of the root broker or the Docker daemon remains a host-level security incident.

## Components and trust boundaries

### Watchdog runtime

- Runs as the dedicated `docker-watchdog` system account for system installations.
- Does not join the host's `docker` group.
- Does not mount or open `/var/run/docker.sock`.
- Uses the Python standard-library broker client over `/run/docker-watchdog/broker.sock`.
- Receives only the broker responses needed for container discovery, inspection and restart decisions.

### Privileged broker

- Runs as a separate root-owned systemd service.
- Is installed under `/usr/libexec/docker-watchdog/`; executable code and ownership marker are root-owned and not writable by the Watchdog account.
- Is the only Docker Watchdog component that opens the Docker Engine Unix socket.
- Uses the Docker Engine HTTP API over the Unix socket. It does not expose a generic Docker API proxy.
- Uses systemd hardening, including a restricted address family, read-only system paths and a dedicated runtime directory.

The broker still has the host-level authority inherent in Docker socket access. Keep its code, service unit, configuration and installation path writable only by root.

## Broker socket

Default path: `/run/docker-watchdog/broker.sock`.

- Parent directory: root-owned `/run/docker-watchdog`, mode `0755`, not group/world writable.
- Socket: root-owned, dedicated `docker-watchdog` group, mode `0660`.
- Client authorization: Linux `SO_PEERCRED`; the broker accepts the configured client UID and root (UID 0) for administrative CLI use. Root already has direct access to the Docker Engine socket, so allowing it through the broker grants no new privilege; it only uses the same restricted protocol instead of the raw Docker API. Any other UID is rejected.
- The socket path may be changed only to a `.sock` file directly inside `/run/docker-watchdog` using `WATCHDOG_BROKER_SOCKET`.
- The Watchdog client fails closed if the socket is missing or inaccessible.

The dedicated socket group is not the Docker group. Membership grants access to the limited broker protocol, not direct Docker socket access.

## Allowed protocol

The broker accepts newline-delimited JSON requests with a strict size limit, bounded timeouts and exact action schemas. Unknown actions, unexpected fields, invalid IDs and malformed framing are rejected.

| Action | Capability |
|---|---|
| `list_monitored` | List container IDs and Docker names carrying the configured enable label with value `true`. |
| `inspect` | Inspect a container only when its live enable label is `true`; return a restricted status/name/health snapshot and restart eligibility. |
| `restart` | Re-inspect the live container and its labels immediately before the operation; restart only when both enable and restart labels are `true`. |

No arbitrary Docker API passthrough, exec, create, delete, image, volume or network operations are exposed.

Container IDs are validated before use. The broker never trusts a client-supplied restart decision or cached label state.

## Installation and updates

### System installation

The system installer creates the dedicated account/group, installs the root-owned broker and service, and configures the Watchdog runtime to run without Docker socket access. It does not change Docker socket permissions and does not add the Watchdog account to the Docker group.

### Global npm CLI distribution

Installing or updating the npm package does not run privileged commands and does not create a separate production project root. The system installer remains responsible for `/opt/docker-watchdog`, the dedicated runtime account, broker, socket and scheduler. The npm launcher delegates to the system-owned runtime when the installation marker exists.

Use the common system installer and uninstaller for either CLI distribution. Do not use a per-user `DOCKER_WATCHDOG_HOME` or XDG data directory for a production host deployment. Broker installation/removal remains an explicit root operation owned by the system installer. Broker removal requires the exact confirmation `REMOVE`; cleanup removes an account, group or group membership only when the root-owned broker marker records that the installer created or added it. Pre-existing accounts and groups are preserved.

See [PATHS.md](PATHS.md) for the canonical path and migration contract.

## Verification and limitations

CI covers broker protocol validation, action allowlisting, live-label restart gating, runtime adapter behavior, configuration validation, installer/CLI behavior, ShellCheck, Python syntax and npm packaging.

The ordinary CI suite does not connect to a production Docker daemon or perform a host penetration test. Before deployment, verify the broker service, socket owner/mode, client UID authorization and the absence of Docker socket access for the Watchdog runtime on the target host.

A green CI run proves only the checks included in that workflow; it is not a certification of the deployed host or Docker daemon.
