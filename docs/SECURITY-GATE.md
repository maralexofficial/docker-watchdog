# Security gate — P1/P2 implementation review

**Reviewed branch:** `main`  
**Reviewed baseline:** `7f68db433368ac26b578c1c3989f715df725bd8b`  
**Security-gate changes:** broker hardening and regression tests  
**Scope:** repository implementation and CI. No production host, Docker daemon, credentials, ntfy endpoint or SMTP service was accessed.

## Executive result

The restricted broker architecture is a meaningful reduction in runtime privilege, but this gate does **not** certify the deployed host or establish that Docker Watchdog is completely secure.

The broker now rejects duplicate JSON object keys, derives peer identity exclusively from Linux `SO_PEERCRED`, validates UID/GID argument ranges, and refuses a Docker endpoint that is not a root-owned Unix socket. Regression tests cover the peer-credential helper, duplicate-key rejection and rejection of a regular file as a Docker endpoint.

The Watchtower marker directory remains a deliberate shared trust boundary. Any container or host process with write access to that directory can influence maintenance markers. Its safety therefore depends on tightly restricting the volume mount to the trusted Watchtower hook and Watchdog runtime. A marker's content is not an authentication mechanism.

## Controls verified by source inspection

- Watchdog Docker operations are routed through the restricted broker client.
- The broker exposes only `list_monitored`, `inspect` and `restart`.
- Restart eligibility is re-read from live Docker labels immediately before the restart request.
- Broker requests have a bounded size, timeout and strict action/field allowlist.
- The broker checks the kernel-reported peer UID.
- The generated systemd broker unit is bounded to `CAP_CHOWN`, permits only Unix sockets, and applies filesystem, device, process-visibility, namespace and realtime restrictions.
- The broker socket directory must be root-owned and not group/world writable; the socket is assigned the dedicated broker group and mode `0660`.
- The system installer creates a separate runtime account and does not add it to the Docker group.
- The configuration loader parses a constrained dotenv subset as data rather than sourcing it as shell.
- The system uninstaller requires its installation ownership marker and refuses symlinked installation roots.
- The npm uninstaller requires a regular ownership marker and a canonical, non-symlink project root.
- The npm launcher only applies mode `0700` when it creates the project root; it does not chmod an existing root.
- Watchtower marker paths reject invalid container names, symlinked marker files and non-regular marker files; malformed and stale markers fail closed.

## Changes made by this gate

1. `broker.py` rejects duplicate JSON keys rather than silently accepting the last occurrence.
2. `broker.py` uses a dedicated `peer_credentials()` helper backed by `SO_PEERCRED`.
3. `broker.py` validates configured client UID and socket GID as non-negative Linux identifier values.
4. The broker refuses Docker endpoints that are not root-owned Unix sockets.
5. The generated broker service is hardened with a minimal capability bounding set and additional systemd sandbox restrictions.
6. `tests/broker.py` adds regression coverage for kernel peer credentials, duplicate keys and invalid Docker endpoint file types; `tests/security-regression.sh` checks the service sandbox directives.

## Remaining risks and required deployment validation

| Area | Status | Required next validation |
|---|---|---|
| Real broker socket permissions and service identity | Not host-verified | Inspect service, directory/socket owner, group, mode and effective UID on the target Linux host |
| Unauthorized peer rejection | Helper/unit coverage only | Run a live broker Unix-socket test with a second unprivileged UID and prove it receives no action |
| Docker API behavior | Mocked/in-process coverage | Run disposable-container lifecycle tests against a dedicated test Docker daemon |
| Broker service hardening | Source reviewed | Verify effective systemd sandbox settings using `systemd-analyze security` and inspect actual unit |
| Watchtower shared marker directory | Trust boundary documented | Ensure only the trusted Watchtower hook and Watchdog can write; remove write mounts from all other containers |
| npm uninstaller deletion safety | Marker and canonical-path checks present | Add adversarial tests for unrelated directories, symlink swaps and marker forgery before relying on it for unattended cleanup |
| Host compromise resistance | Not in scope | Broker/root or Docker daemon compromise remains a host-level incident |

## Important limitations

- The normal CI suite does not run a real Docker daemon lifecycle.
- The peer-credential regression test exercises kernel credential retrieval and the UID comparison/rejection function using a local Unix socket pair; it does not yet prove rejection of a different UID against a live broker process.
- Source inspection and green CI do not prove the target server has the expected file ownership, group membership, systemd sandbox or socket state.
- A compromised root broker or Docker daemon can compromise the host.
- A compromised process/container with write access to the Watchtower marker volume can forge or remove markers.
- This gate is not a penetration test, formal security audit or certification.

## Gate decision

**Status: PARTIALLY PASSED — deployment security validation remains open.**

The broker hardening and regression checks are implemented. P3 should not be treated as a security sign-off or as permission to deploy. Before production use, complete the live host checks above, especially the unauthorized-peer test and the Watchtower volume access review.

No version was changed, no release/tag was created, no npm package was published and no server was modified as part of this gate.
