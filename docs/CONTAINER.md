# Container deployment (P3)

## Design

The Dockerfile pins the Debian 13 slim multi-architecture base-image index digest and the Debian package snapshot timestamp. Update these pins deliberately when refreshing the base image or security packages; CI builds the pinned inputs but does not claim byte-identical image layers across independent builders.

The container runs the existing Bash/Python runtime as a fixed non-root UID/GID. Before its first check, the entrypoint validates that `.env`, `var/` and `log/` are actual persistent mounts; missing mounts, unsafe symlinks or unwritable storage cause startup to fail instead of falling back to the image layer. It is an application container only: no Docker daemon or CLI, no Docker socket, no privileged mode, no host PID/network, no added Linux capabilities, and no Docker group membership. The root filesystem is read-only; state and logs are explicit writable mounts; /tmp is a small tmpfs.

The host restricted broker remains the only component with Docker Engine access. It authorizes clients using Linux SO_PEERCRED. The container's host-visible UID must exactly match the UID configured in the broker. The supplied Compose profile uses userns_mode: host to preserve that numeric UID mapping. Do not use this profile with rootless Docker or a daemon configured for user-namespace remapping. The container still has no host PID, host network or elevated capabilities.

## 1. Prepare host identity and broker

Choose an unused numeric UID (default 10001) and check it first:

```bash
getent passwd 10001 || true
```

If it is already assigned, choose another unused UID and use it consistently for the host account, image build arguments and Compose configuration.

Create a dedicated host account:

```bash
sudo useradd --system --uid 10001 --no-create-home --home-dir /nonexistent \
  --shell /usr/sbin/nologin docker-watchdog-container
```

Prepare the project-root .env from .env.example and configure the broker socket and Docker labels. Keep secrets in this protected runtime configuration; do not copy them into the image or Compose interpolation file.

Install the restricted broker from this checkout, authorizing the dedicated host account:

```bash
sudo env DOCKER_WATCHDOG_INSTALL_DIR="$PWD" \
  DOCKER_WATCHDOG_CLIENT_USER=docker-watchdog-container \
  bash scripts/install-broker.sh
```

The installer creates the dedicated socket group, adds the host account to it, and installs the root-owned broker. It also prepares project-local var/ and log/ directories for that account. It does not add the account to the Docker group.

Obtain the socket group GID and verify the socket:

```bash
getent group docker-watchdog
stat -c '%U:%G %a %n' /run/docker-watchdog/broker.sock
```

The socket must be owned by root, group docker-watchdog, mode 660.

## 2. Configure Compose

Copy the deployment interpolation example:

```bash
cp docker/container.env.example .container.env
chmod 600 .container.env
nano .container.env
```

Set WATCHDOG_BROKER_GID to the numeric GID returned by getent group docker-watchdog. If you selected another UID, update WATCHDOG_CONTAINER_UID and rebuild with that same UID. Keep WATCHDOG_CONTAINER_GID consistent with the image's primary GID. Compose adds the broker group by numeric GID.

The Compose file mounts the project-root .env read-only, state and logs read/write, and only the single broker socket endpoint. The broker must be running before the Compose service is created.

### Use the prebuilt Docker Hub image

The public repository is [maralexofficial/docker-watchdog](https://hub.docker.com/r/maralexofficial/docker-watchdog). Release workflows publish the immutable version tag (for example `maralexofficial/docker-watchdog:1.1.0`) and update `latest` after the release validation suite succeeds. For an already existing release tag, a maintainer must manually dispatch the Release workflow with that exact tag; ordinary pushes to `main` do not publish images.

After the image has been published, pull and start it without building locally:

```bash
docker compose --env-file .container.env -f compose.container.yml pull
docker compose --env-file .container.env -f compose.container.yml up -d
```

### Build locally (optional)

For development, customization or when testing an unpublished source revision, build and start from the checked-out source:

```bash
docker compose --env-file .container.env -f compose.container.yml up --build -d
```

Inspect:

```bash
docker compose --env-file .container.env -f compose.container.yml ps
docker compose --env-file .container.env -f compose.container.yml logs --tail=100 docker-watchdog
```

The runner starts one check immediately and then starts another check after each configured interval (default 60 seconds). It waits for each check to finish before starting the next cycle. Failed checks are logged and retried at the next interval, not in a rapid retry loop. SIGTERM/SIGINT is forwarded to the active check and the runner exits cleanly. The interval must be between 10 and 86400 seconds.

For a one-shot diagnostic run:

```bash
docker compose --env-file .container.env -f compose.container.yml run --rm \
  --entrypoint /usr/local/bin/docker-watchdog-entrypoint docker-watchdog --once
```

## 3. Mount and security contract

| Host source | Container target | Mode | Purpose |
|---|---|---|---|
| Project .env | /opt/docker-watchdog/.env | Read-only | Runtime config and secrets |
| Project var/ | /opt/docker-watchdog/var/ | Read/write | State, reports, lock and Watchtower markers |
| Project log/ | /opt/docker-watchdog/log/ | Read/write | Technical and monitoring logs |
| /run/docker-watchdog/broker.sock | Same path | Read-only bind mount | Restricted broker protocol only |

The socket mount is a single socket file, not the Docker socket and not the whole host runtime directory. The host account UID must match the container's host-visible UID; supplementary group access must match the broker socket GID.

Application files are root-owned and read-only to the runtime user. .dockerignore excludes .env, runtime state and logs. Compose sets read_only, drops all capabilities, enables no-new-privileges, sets resource limits and uses a small no-exec /tmp tmpfs.

The var/maintenance path is shared writable state with Watchtower. Mount it only into trusted Watchtower lifecycle hook and Watchdog participants.

## 4. Backup and restore\n\nUse the host-side [persistence utility](../scripts/persistence.py) to create and verify a checksum-protected archive, then restore it into a new empty directory. The archive includes `.env`, `var/` and `log/`, but deliberately excludes the active process lock. It is not encrypted and contains secrets; protect it as confidential data. See [P4 persistence](PERSISTENCE.md) for exact commands, ownership mapping and safety rules.\n\n## 5. Upgrade and removal

For a published Docker Hub release, update `WATCHDOG_IMAGE` in `.container.env` to the desired immutable version tag, then pull and recreate:

```bash
docker compose --env-file .container.env -f compose.container.yml pull
docker compose --env-file .container.env -f compose.container.yml up -d
```

For a source checkout, build the new image locally before replacing the running container:

```bash
docker compose --env-file .container.env -f compose.container.yml build
docker compose --env-file .container.env -f compose.container.yml up -d
```

Compose recreates the container while retaining the host bind-mounted .env, var/ and log/ paths. Keep the previous image locally for rollback. Do not delete these host paths when removing or recreating the container.

Stop/remove only the application container:

```bash
docker compose --env-file .container.env -f compose.container.yml down
```

Broker removal is a separate host operation and must only be performed after stopping the container. Use the broker uninstaller and its explicit REMOVE confirmation. The manually created host account is not automatically removed by the broker uninstaller; remove it only after confirming no other service uses it.

## 6. P3 limitations and host acceptance

CI builds the image and verifies the non-root identity, required runtime files, absence of the Docker CLI/socket and Compose configuration. The broker SO_PEERCRED gate was separately validated in the P1 security host test.

CI additionally verifies that state and log files survive container recreation and image-tag upgrade/rollback while reusing the same host bind mounts. This validates mount persistence semantics, not compatibility of arbitrary future state schema changes. A complete live container-to-broker integration test still requires deployment using the UID/GID mapping above. A successful image build alone does not prove host socket bind-mount or SELinux/AppArmor behavior. Validate broker connectivity with read-only list/inspect operations before enabling scheduled monitoring. Do not use a production container restart as a test.
