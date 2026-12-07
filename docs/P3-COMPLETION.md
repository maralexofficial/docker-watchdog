# P3 completion report — Docker image and runtime

**Phase:** P3 — Docker image  
**Implementation status:** Complete; CI acceptance passed  
**Branch:** `main`  
**Validated commit:** `6ddebc2a2f13752d5f574f36a012eac5de01f984`  
**CI:** [Run #523](https://github.com/maralexofficial/docker-watchdog/actions/runs/47892581410) — success  
**Application version:** `0.14.0` (unchanged)

## 1. Delivered

| Area | Implementation |
|---|---|
| Image | `Dockerfile` based on a pinned Debian 13 slim multi-architecture digest and Debian snapshot timestamp |
| Runtime identity | Non-root UID/GID `10001:10001` by default; configurable at build time |
| Application files | Copied into the image, root-owned and non-writable by the runtime user |
| Dependencies | Bash, Python 3 and required system utilities; no Docker CLI or daemon |
| Entrypoint | `docker/entrypoint.sh`: immediate first check, configurable interval, sequential cycles, bounded retry cadence and SIGTERM/SIGINT handling |
| Compose | `compose.container.yml`: read-only root filesystem, all capabilities dropped, no-new-privileges, resource limits, tmpfs for `/tmp` and explicit mounts |
| Configuration | Host project `.env` mounted read-only |
| State and logs | Host `var/` and `log/` bind mounts |
| Broker | Only the individual host broker socket is mounted read-only; Docker Engine socket is never mounted |
| Documentation | `docs/CONTAINER.md` and README container deployment section |

## 2. Security and runtime properties

- The image contains no Docker CLI or Docker daemon.
- The image contains no `/var/run/docker.sock`.
- The runtime uses a non-root UID/GID.
- The application source and entrypoint are root-owned; the runtime user cannot modify application code.
- Compose enables `read_only: true`, `cap_drop: [ALL]` and `no-new-privileges`.
- No privileged mode, host PID or host network is configured.
- The broker socket is a single endpoint mount, not the Docker socket or the complete host runtime directory.
- The broker still authorizes the client using `SO_PEERCRED`. The host-visible container UID must match the broker's configured client UID.

The Compose profile sets `userns_mode: host` to preserve this UID mapping. It is intended for rootful Docker without user-namespace remapping. Rootless Docker and daemon-level user-namespace remapping are explicitly unsupported by this profile. This is a deployment constraint, not a reason to grant the container Docker-group membership or additional capabilities.

## 3. CI acceptance results

The complete CI run #523 passed, including:

| Check | Result |
|---|---|
| Existing Bash syntax, ShellCheck and integration suite | Passed |
| Python broker/client syntax | Passed |
| Build pinned container image | Passed |
| Runtime UID/GID is non-root `10001:10001` | Passed |
| Root-owned application files and expected runtime layout | Passed |
| Docker CLI and Docker socket absent from image | Passed |
| Read-only bind-mounted Unix socket accepts connection | Passed |
| Container peer credentials report expected UID 10001 | Passed |
| Writable state/log bind mounts work with read-only root filesystem | Passed |
| Writes to immutable image root are rejected | Passed |
| Runtime runner starts a check and forwards SIGTERM to it | Passed |
| Compose configuration parses successfully | Passed |
| Existing npm package tests and packed-archive installation | Passed |

The broker socket test uses a local Unix-socket fixture that checks the kernel-reported peer UID with `SO_PEERCRED` and returns a constrained list response. It validates container-to-socket permissions and UID mapping on the Linux CI Docker host; it is not a production Docker-daemon restart test.

## 4. Operational behavior

- The runner starts one monitoring check immediately.
- It waits for the check to finish before starting the next interval; cycles cannot overlap within the runner.
- The default interval is 60 seconds; accepted range is 10–86400 seconds.
- A failed check is reported and retried on the next interval, without a rapid retry loop.
- SIGTERM/SIGINT is forwarded to the active check and the runner exits.
- Configuration is read from the mounted project-root `.env`.
- State, journals, report metadata and maintenance markers remain under the mounted `var/`; both logs remain under mounted `log/`.

## 5. Remaining deployment validation

P3 implementation and CI acceptance are complete. The following are deployment-specific and have deliberately not been performed:

1. No image or Compose service was deployed on `node1`.
2. No production Watchdog timer, npm runtime, configuration, state, logs or Docker container was changed.
3. SELinux-enforcing host behavior and a custom AppArmor profile were not separately exercised.
4. The real host broker/client UID pair for the container has not yet been provisioned on the target server.
5. No image was pushed to GHCR or another registry.

Before a first target-host deployment, follow `docs/CONTAINER.md`, provision the dedicated host account with the same UID as the image, install the broker for that account, set the actual socket group GID in `.container.env`, and run a read-only broker list/inspect check. Do not test by restarting a production container.

## 6. Phase boundary

**P3 implementation is complete. P4 is not started or authorized by this report.**

P4 will define and implement the final persistent host directory layout, backup/restore, data initialization, recreation/upgrade/rollback behavior and retention/permission acceptance tests. It must preserve the P3 mount contract and must not change the production npm installation without separate approval.

No version bump, tag, release, npm publication, GHCR publication or target-server deployment was performed.
