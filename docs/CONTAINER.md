# Docker container installation

This guide describes the Docker installation path. It uses the repository's `docker-setup.sh` assistant to install the host broker, prepare the dedicated host identity and persistent data, configure Compose, build the application image and start the container.

Choose exactly one deployment method per host: system installation, npm global installation, or Docker container installation. The broker currently authorizes one client UID per installation, plus root for administrative CLI use; do not combine the Docker deployment with an existing system/npm deployment on the same host.

## 1. Requirements and security model

Requirements:

- Linux host with root/sudo access
- Docker Engine running
- Docker Compose v2 plugin (`docker compose`)
- Network access to clone the repository and download build dependencies

The container runs the Bash/Python runtime as a fixed non-root UID/GID (defaults: 10001:10001). The setup assistant creates the dedicated host account and group, installs the restricted host broker and prepares the Compose environment.

The application container does not receive the Docker Engine socket, Docker CLI, privileged mode, host PID/network, added Linux capabilities or Docker group membership. The root filesystem is read-only; state and logs are explicit writable mounts; `/tmp` is a small tmpfs.

The host restricted broker is the only component with Docker Engine access. It authorizes the application using Linux `SO_PEERCRED`. The container's host-visible UID must match the UID configured in the broker. The supplied Compose profile uses `userns_mode: host` to preserve that numeric UID mapping. Do not use this profile with rootless Docker or a daemon configured for user-namespace remapping.

## 2. Install with the setup assistant

Clone the source and run the assistant:

```bash
git clone https://github.com/maralexofficial/docker-watchdog.git
cd docker-watchdog
sudo bash docker-setup.sh
```

The assistant performs these operations:

1. Validates Linux, root privileges, Docker Engine and Compose v2.
2. Creates the dedicated `docker-watchdog-container` host user/group if they do not already exist.
3. Copies the source into `/opt/docker-watchdog-container`, preserving existing `.env`, `.container.env`, state and logs on a recognized re-run.
4. Creates a protected `.env` from `.env.example` when needed.
5. Installs the shared restricted broker and authorizes the container account's UID.
6. Creates or validates `.container.env` with UID/GID, broker socket group and persistent host paths.
7. Validates Compose, builds the application image and starts the service.
8. Verifies that the container remains running and that the broker socket has the expected owner, group and mode.

Default host paths:

| Purpose | Host path |
|---|---|
| Project and runtime root | `/opt/docker-watchdog-container` |
| Main configuration | `/opt/docker-watchdog-container/.env` |
| Compose environment | `/opt/docker-watchdog-container/.container.env` |
| Compose definition | `/opt/docker-watchdog-container/compose.container.yml` |
| Technical and monitoring logs | `/opt/docker-watchdog-container/log/` |
| State and maintenance markers | `/opt/docker-watchdog-container/var/` |
| Uninstaller | `/usr/local/bin/docker-watchdog-container-uninstall` |
| Host broker socket | `/run/docker-watchdog/broker.sock` |

The assistant builds the image locally from the checked-out source. It does not publish an image to Docker Hub.

## 3. Configuration and verification

Review the application configuration. It may contain notification credentials:

```bash
sudo nano /opt/docker-watchdog-container/.env
sudo chmod 0640 /opt/docker-watchdog-container/.env
```

Inspect the Compose deployment and service status:

```bash
sudo docker compose \
  --env-file /opt/docker-watchdog-container/.container.env \
  -f /opt/docker-watchdog-container/compose.container.yml config --quiet

sudo docker compose \
  --env-file /opt/docker-watchdog-container/.container.env \
  -f /opt/docker-watchdog-container/compose.container.yml ps

sudo docker compose \
  --env-file /opt/docker-watchdog-container/.container.env \
  -f /opt/docker-watchdog-container/compose.container.yml logs --tail=100
```

The container starts one check immediately and then starts another check after each configured interval (default 60 seconds). It waits for each check to finish before starting the next cycle. Failed checks are logged and retried at the next interval, not in a rapid retry loop. SIGTERM/SIGINT is forwarded to the active check and the runner exits cleanly. The interval must be between 10 and 86400 seconds.

For a one-shot diagnostic run:

```bash
sudo docker compose \
  --env-file /opt/docker-watchdog-container/.container.env \
  -f /opt/docker-watchdog-container/compose.container.yml \
  run --rm --entrypoint /usr/local/bin/docker-watchdog-entrypoint docker-watchdog --once
```

## 4. Mount and security contract

| Host source | Container target | Mode | Purpose |
|---|---|---|---|
| `/opt/docker-watchdog-container/.env` | `/opt/docker-watchdog/.env` | Read-only | Runtime config and secrets |
| `/opt/docker-watchdog-container/var/` | `/opt/docker-watchdog/var/` | Read/write | State, reports, lock and Watchtower markers |
| `/opt/docker-watchdog-container/log/` | `/opt/docker-watchdog/log/` | Read/write | Technical and monitoring logs |
| `/run/docker-watchdog/broker.sock` | Same path | Socket bind mount | Restricted broker protocol only |

The socket mount is a single socket file, not the Docker socket and not the whole host runtime directory. The host account UID must match the container's host-visible UID; supplementary group access must match the broker socket GID.

Application files are root-owned and read-only to the runtime user. `.dockerignore` excludes `.env`, runtime state and logs. Compose sets `read_only`, drops all capabilities, enables no-new-privileges, sets resource limits and uses a small no-exec `/tmp` tmpfs.

The `var/maintenance` path is shared writable state with Watchtower. Mount it only into trusted Watchtower lifecycle hook and Watchdog participants.

## 5. Backup, upgrade and rollback

Use the host-side [persistence utility](../scripts/persistence.py) to create and verify a checksum-protected archive, then restore it into a new empty directory. The archive includes `.env`, `var/` and `log/`, but deliberately excludes the active process lock. It is not encrypted and contains secrets; protect it as confidential data. See [PERSISTENCE.md](PERSISTENCE.md) for exact commands, ownership mapping and safety rules.

To update a source-based deployment, fetch the desired source revision, review it, and rerun the setup assistant. Before upgrading, back up `.env`, `var/` and `log/`. The assistant preserves these directories and rebuilds/recreates the Compose service.

For manual Compose operations:

```bash
sudo docker compose \
  --env-file /opt/docker-watchdog-container/.container.env \
  -f /opt/docker-watchdog-container/compose.container.yml build

sudo docker compose \
  --env-file /opt/docker-watchdog-container/.container.env \
  -f /opt/docker-watchdog-container/compose.container.yml up -d
```

Keep the previous image locally for rollback. Compose recreates the container while retaining the host bind-mounted configuration, state and logs. Do not delete these host paths when removing or recreating the container.

## 6. Uninstallation

Use the unified Docker deployment uninstaller:

```bash
sudo docker-watchdog-container-uninstall
```

The uninstaller displays the resources it intends to remove and requires the exact confirmation `REMOVE`. A declined or incorrect confirmation leaves the installation untouched.

It stops and removes the Compose project with `down --remove-orphans`, removes the Docker installation root and command link, and removes broker/user/group resources only when valid ownership markers prove that they belong to this Docker installation.

It does not remove unrelated containers, images, volumes, Docker daemon configuration or other application data. Review the confirmation summary before proceeding. Back up `.env`, `var/` and `log/` first if they must be retained.

## 7. CI scope and host acceptance

CI validates the container image, runtime identity, required files, absence of Docker CLI/socket access in the application image, Compose configuration, persistence behavior and broker protocol tests. These checks do not replace validation on the target host: host socket bind-mount behavior and local SELinux/AppArmor policy can differ.

After installation, verify the broker service and socket before relying on scheduled monitoring:

```bash
sudo systemctl status docker-watchdog-broker.service
sudo stat -c '%U:%G %a %n' /run/docker-watchdog/broker.sock
```

Do not use production container restarts as a test.
