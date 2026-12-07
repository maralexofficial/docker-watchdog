# Security gate — P1/P2 implementation and host validation

**Reviewed branch:** `main`  
**Implementation baseline:** P1/P2 and subsequent broker hardening  
**Host validation date:** 2026-12-07  
**Host:** Debian GNU/Linux 13 (Trixie), Docker Engine 29.9.1  
**Scope:** Repository implementation, CI and a temporary isolated broker installation on the target Linux host.

## Executive result

The restricted broker architecture is implemented and its host deployment controls were exercised on the target server. The checks below demonstrate that the broker could access the Docker Engine through the Docker socket group while the Watchdog client remained limited to the broker protocol. The host test did not exercise a restart against a disposable container and is not a penetration test or security certification.

The broker rejects duplicate JSON object keys, derives peer identity from Linux `SO_PEERCRED`, validates UID/GID ranges and refuses a Docker endpoint that is not a root-owned Unix socket. The broker exposes only `list_monitored`, `inspect` and `restart`; restart eligibility is re-read from live Docker labels immediately before the operation.

The Watchtower marker directory remains a deliberate shared trust boundary. Any container or host process with write access to that directory can influence maintenance markers. Its safety depends on restricting the mount to trusted Watchtower hook and Watchdog participants. Marker content is not an authentication mechanism.

## Repository and CI controls

- Watchdog Docker operations are routed through the restricted broker client.
- The broker exposes only `list_monitored`, `inspect` and `restart`.
- Restart eligibility is re-read from live Docker labels immediately before a restart request.
- Broker requests have bounded size, timeouts, strict schemas and an action/field allowlist.
- The broker checks the kernel-reported peer UID.
- The broker refuses Docker endpoints that are not root-owned Unix sockets.
- The generated systemd broker unit is bounded to `CAP_CHOWN`, permits only Unix sockets and applies filesystem, device, process-visibility, namespace and realtime restrictions.
- The broker socket directory is root-owned and not group/world writable; the socket uses the dedicated broker group and mode `0660`.
- The system installer creates a separate runtime account and does not add that account to the Docker group.
- The configuration loader parses a constrained dotenv subset as data rather than sourcing it as shell.
- System and npm uninstallers use ownership markers and guarded paths.
- Watchtower marker paths reject invalid container names, symlinked marker files and non-regular marker files; malformed and stale markers fail closed.
- The broker's Docker socket access is granted through the systemd unit's `SupplementaryGroups=docker`; `CAP_DAC_OVERRIDE` is not granted.

The named-container discovery change is covered by CI: the public broker list returns container names and IDs, while the internal Watchdog adapter explicitly requests IDs only. The CI run associated with commit `f6323f0` completed successfully (workflow run [#488](https://github.com/maralexofficial/docker-watchdog/actions/runs/47888070558)).

## Live host validation — 2026-12-07

A temporary test installation was created under `/opt/docker-watchdog-broker-test`. It used a separate test configuration and did not replace or modify the production npm runtime, production Watchdog timer, production `.env`, logs or state.

### Service identity and systemd sandbox

Observed on the host:

- Broker service: active and running during the test.
- Service identity: UID 0 / GID 0.
- Supplementary group: Docker group GID 989.
- Effective capability bounding set: `CAP_CHOWN` only.
- Effective capability set: `CAP_CHOWN` only.
- `NoNewPrivileges=yes`, `ProtectSystem=strict`, `PrivateDevices=yes`, `ProtectProc=invisible`, `ProcSubset=pid`, `RestrictNamespaces=yes`, `RestrictRealtime=yes`, `RestrictAddressFamilies=AF_UNIX`.
- Docker socket: `root:docker`, mode `0660`.
- Broker socket: `root:docker-watchdog`, mode `0660`.
- Broker socket directory: `root:root`, mode `0755`.

The broker therefore accessed Docker through the supplementary Docker group without receiving `CAP_DAC_OVERRIDE`. A separate `systemd-analyze security` score was not collected and is not claimed here.

### Protocol and Docker API checks

All checks below were executed against the live temporary broker:

| Test | Result |
|---|---|
| Authorized client lists monitored containers with names and IDs | Passed |
| Authorized client lists monitored containers with `--ids-only` | Passed |
| Inspect Watchtower | Passed; running, healthy, restart not allowed |
| Inspect docker-mailserver | Passed; running, healthy, restart not allowed |
| Inspect Portainer | Passed; running, health unavailable, restart not allowed |
| Unauthorized root peer attempts `list` | Rejected with `Unauthorized broker client` |
| Restart of a production container | Not attempted |
| Restart lifecycle with a disposable container | Not tested |

The broker discovered the expected three monitored containers: `watchtower`, `docker-mailserver` and `portainer`. All three returned `restart_allowed=false`. No production container was restarted or otherwise intentionally modified during these checks.

The unauthorized peer check used UID 0 while the broker was configured to authorize the dedicated client UID 995. The broker rejected the request. This verifies the live peer-UID gate for that unauthorized peer; it does not replace broader adversarial or multi-UID testing.

### Cleanup and production non-interference

The temporary broker was removed using the repository uninstaller after verifying its root-owned ownership marker:

- Broker systemd unit: removed.
- Broker service: inactive / unit not found.
- Broker executable and ownership marker directory: removed.
- Broker socket: removed.
- Installer-created `docker-watchdog` test user and group: removed.
- Temporary project root `/opt/docker-watchdog-broker-test`: removed separately.
- Production `docker-watchdog.timer`: remained active and enabled.
- Production Watchdog check completed successfully and reported 3 up, 0 down, 0 unknown/starting, 0 restart attempts.
- Global npm package remained `@maralexofficial/docker-watchdog@0.14.0`.

The temporary test did not change the production npm installation, production configuration, logs, state files, Docker containers, images, volumes or Docker daemon configuration.

## Remaining risks and required validation

| Area | Status | Required next validation |
|---|---|---|
| Broker service identity, socket permissions and effective capabilities | Host-verified | Re-verify after any production broker installation or service-unit change |
| Live unauthorized peer rejection | Host-verified for UID 0 versus authorized UID 995 | Add broader adversarial tests with additional unprivileged UIDs |
| Docker discovery and restricted inspection | Host-verified against three running containers | Retain automated regression coverage |
| Real restart authorization and Docker lifecycle | Not host-tested | Use a disposable container and explicitly verify both allowed and denied restart paths before production activation |
| Watchtower shared marker directory | Trust boundary documented | Ensure only trusted Watchtower hook and Watchdog participants can write |
| npm uninstaller deletion safety | Marker and canonical-path checks present | Continue adversarial tests for unrelated directories, symlink swaps and marker forgery |
| Host compromise resistance | Not in scope | Broker/root or Docker daemon compromise remains a host-level incident |

## Important limitations

- The live host test did not perform a Docker restart operation.
- No disposable test container was created for this validation.
- The test did not run a formal penetration test, exhaustive UID matrix or `systemd-analyze security` assessment.
- A compromised root broker or Docker daemon can compromise the host.
- A compromised process/container with write access to the Watchtower marker volume can forge or remove markers.
- Green CI and the host checks above do not constitute a formal security audit or certification.

## Gate decision

**Status: PARTIALLY PASSED — broker host validation passed for the exercised paths; restart lifecycle and remaining deployment trust-boundary checks remain open.**

P1/P2 broker controls and the exercised live host checks passed. This result is not blanket production clearance and does not authorize P3 or a production broker rollout by itself. A disposable-container restart lifecycle test and Watchtower marker-volume access review remain outstanding.

No version was changed, no release/tag was created and no npm package was published as part of this validation.
