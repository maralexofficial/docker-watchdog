# Docker Watchdog

A lightweight, modular Bash application that monitors Docker containers, reports state changes and performs bounded automatic recovery. Docker Watchdog coordinates with Watchtower lifecycle updates and provides local event logging, ntfy notifications and SMTP email.

It is designed for Linux hosts and complements Docker and Watchtower; it does not replace either service.

## Contents
- [Features](#features)
- [Requirements](#requirements)
- [Installation](#installation)
- [Canonical installation paths](#canonical-installation-paths)
- [Configuration](#configuration)
- [Docker labels](#docker-labels)
- [Notifications and reports](#notifications-and-reports)
- [Logging](#logging)
- [Watchtower integration](#watchtower-integration)
- [CLI reference](#cli-reference)
- [Scheduling](#scheduling)
- [Container deployment](#container-deployment)
- [Uninstallation](#uninstallation)
- [Development and releases](#development-and-releases)
- [Documentation](#documentation)

## Features
- Label-based monitoring: selects only containers with watchdog.enable=true.
- Opt-in recovery: restarts a failed container only when watchdog.restart=true is also set.
- Bounded recovery with per-container attempt limits and cooldowns.
- Health-aware Docker lifecycle handling; uncertain inspections do not trigger recovery.
- Watchtower lifecycle hooks and per-container maintenance markers.
- Three independent event outputs: monitoring log, ntfy and SMTP.
- Shared message templates; container-specific event messages include the Docker container name.
- Historical daily reports with event journals, per-container summaries and downtime accounting.
- Separate technical and monitoring logs with independent size limits and rotation.
- Guided system installer and optional global npm package.
- Restricted Docker action broker; the Watchdog runtime never receives the Docker socket.

## Requirements
- Linux, Bash, Python 3 and access to the Docker Engine through the restricted broker.
- curl when ntfy or SMTP delivery is enabled.
- Node.js 22 or newer for the optional npm CLI distribution.

## Installation

Docker Watchdog supports three deployment methods. Choose **one runtime deployment**: the system installer or the Docker container. The npm package is an optional CLI distribution and can be used alongside the system installation; it is not a separate monitoring runtime.

### 1. Recommended: system installer

```bash
curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/install.sh | sudo bash
```

The installer uses the canonical host paths documented below. During setup, choose one scheduler:
- systemd timer (recommended): starts after boot and runs a check every minute.
- Cron: installs `/etc/cron.d/docker-watchdog`.
- Manual: installs the command without recurring execution.

Git is not required. Existing `.env` configuration and runtime data are preserved during reinstallation.

After installation:

```bash
sudo docker-watchdog status
sudo nano /opt/docker-watchdog/.env
sudo docker-watchdog check
```

For reproducible deployments, pin the installer to a full commit SHA rather than mutable `main`. See [reproducible installer source selection](docs/RELEASING.md#reproducible-installer-source-selection).

### 2. Docker container image

Docker Watchdog can also run as a hardened, non-root Docker container. The application container does not receive the Docker Engine socket; a restricted host-side broker performs the permitted Docker operations.

The prebuilt image is intended to be pulled from the public Docker Hub repository:

```bash
docker pull maralexofficial/docker-watchdog:1.1.0
```

**Availability note:** the Docker Hub repository is public, but automated publication of the prebuilt image is not yet enabled. Until the image is published, build it locally from the repository using the instructions in [Container deployment](docs/CONTAINER.md). Once published, the same Compose configuration can use the prebuilt image without a local build.

The container deployment requires host broker installation, matching UID/GID configuration, persistent configuration/state/log mounts and the broker socket. Follow the complete [Container deployment guide](docs/CONTAINER.md); do not start the container using only the `docker pull` command.

### 3. Optional: global npm CLI

The npm package distributes the CLI entry point. It is **not** a separate host installation and does not create a per-user data tree, broker or scheduler.

```bash
sudo npm install --global @maralexofficial/docker-watchdog@1.1.0
curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/install.sh | sudo bash
```

The system installer owns the shared runtime, configuration, broker and scheduler. The npm launcher uses `/opt/docker-watchdog` by default and delegates to the system-owned runtime when its ownership marker is present. Do not configure `DOCKER_WATCHDOG_HOME` or `XDG_DATA_HOME` to create a parallel production data root. Use the common system uninstaller.

## Canonical installation paths

The following host paths are the single supported system-installation layout:

| Purpose | Canonical host path |
|---|---|
| Project, configuration, state and logs | `/opt/docker-watchdog/` |
| Main configuration | `/opt/docker-watchdog/.env` |
| Technical log | `/opt/docker-watchdog/log/watchdog.log` |
| Monitoring event log | `/opt/docker-watchdog/log/monitoring.log` |
| Persistent state and journals | `/opt/docker-watchdog/var/states/` |
| Watchtower maintenance markers | `/opt/docker-watchdog/var/maintenance/` |
| Check lock | `/opt/docker-watchdog/var/watchdog.lock` |
| CLI | `/usr/local/bin/docker-watchdog` |
| Uninstaller | `/usr/local/bin/docker-watchdog-uninstall` |
| Broker executable | `/usr/libexec/docker-watchdog/broker.py` |
| Broker ownership marker | `/usr/libexec/docker-watchdog/.docker-watchdog-broker` |
| Broker socket | `/run/docker-watchdog/broker.sock` |
| systemd units | `/etc/systemd/system/docker-watchdog*.service` and `docker-watchdog.timer` |
| Cron schedule (if selected) | `/etc/cron.d/docker-watchdog` |

The broker socket is runtime state under `/run`; it is not persistent application data. The Docker Engine socket `/var/run/docker.sock` is accessed only by the restricted broker, never by the Watchdog runtime.

### Important path distinctions

- **Host system/npm:** use the canonical host layout above. The npm package is only a CLI distribution; it does not establish an independent per-user installation.
- **Development checkout:** the executable resolves its project root from the checkout location. Keep development configuration in that checkout's `.env`; do not confuse this with the production host layout.
- **Container deployment:** `/opt/docker-watchdog` is the container-internal project/data mount point. It is a separate filesystem namespace, not another host installation root. The broker socket is bind-mounted from the host at the same socket path.
- **Overrides:** `DOCKER_WATCHDOG_INSTALL_DIR`, `DOCKER_WATCHDOG_BIN_DIR` and related installer overrides are intended for isolated tests. Production installation and removal enforce the canonical paths.

See [the authoritative path and migration contract](docs/PATHS.md) before changing any paths or migrating an existing host.

## Configuration

The system installer creates `/opt/docker-watchdog/.env` from `.env.example`. Keep it private; it may contain notification credentials.

```bash
sudo nano /opt/docker-watchdog/.env
sudo chmod 0600 /opt/docker-watchdog/.env
```

For a development checkout:

```bash
cp .env.example .env
chmod 600 .env
```

Configuration is parsed as data, not executed as shell code. See the [configuration reference](docs/CONFIGURATION.md) for settings, defaults and validation rules.

## Docker labels

```yaml
services:
  app:
    image: your-image:latest
    labels:
      watchdog.enable: "true"
      watchdog.restart: "true"
```

- `watchdog.enable=true` includes the container in monitoring.
- `watchdog.restart=true` opts it into automatic recovery.
- Omit `watchdog.restart` or set it to false to monitor and notify without automatic restarts.

Label names can be changed with `WATCHDOG_LABEL` and `WATCHDOG_RESTART_LABEL`. Recreate containers after changing labels.

## Notifications and reports

The three independent event outputs are:
1. Monitoring event log (enabled by default).
2. ntfy over HTTP (optional).
3. SMTP email (optional).

Example ntfy configuration:

```dotenv
NTFY_ENABLED=true
NTFY_SERVER=https://ntfy.example.net
NTFY_TOPIC=docker-monitoring
NTFY_TOKEN=tk_replace_with_your_token
```

Example SMTP configuration:

```dotenv
SMTP_ENABLED=true
SMTP_HOST=mail.example.net
SMTP_PORT=587
SMTP_SECURITY=starttls
SMTP_USERNAME=watchdog@example.net
SMTP_PASSWORD=replace-with-your-mailbox-password
SMTP_FROM=watchdog@example.net
SMTP_TO=admin@example.net
```

ntfy and SMTP can be enabled independently or together. Credentials belong only in the project-root `.env`.

### Daily reports

The daily report aggregates persisted events and durations for the report day, includes per-container totals and a current status snapshot, and is sent after `WATCHDOG_DAILY_REPORT_TIME` in `WATCHDOG_TIMEZONE`. The report is marked sent only after all enabled outputs succeed; a later check retries failed delivery. Event journals are retained for 90 days and cleaned after successful report delivery.

### Test delivery

```bash
sudo docker-watchdog notify-test
sudo docker-watchdog notify-test log
sudo docker-watchdog notify-test ntfy
sudo docker-watchdog notify-test smtp
sudo docker-watchdog notify-test all

sudo docker-watchdog report-test
sudo docker-watchdog report-test all
```

For a system installation, use sudo. A selected disabled output is an error. `report-test` uses placeholder data and does not alter real report history or sent state.

## Logging

Both logs are stored under the canonical project root:

| Log | Default path | Purpose |
|---|---|---|
| Monitoring event log | `/opt/docker-watchdog/log/monitoring.log` | Same rendered event message body sent to ntfy and SMTP; container events include the container name. |
| Application log | `/opt/docker-watchdog/log/watchdog.log` | Technical diagnostics with DEBUG, INFO, WARN and ERROR levels. |

Both are enabled by default and can be disabled independently. Each has separate size and retention settings.

```dotenv
MONITORING_LOG_ENABLED=true
MONITORING_LOG_FILE=./log/monitoring.log
MONITORING_LOG_MAX_SIZE_MB=10
MONITORING_LOG_ROTATIONS=5

WATCHDOG_LOG_ENABLED=true
WATCHDOG_LOG_FILE=./log/watchdog.log
WATCHDOG_LOG_LEVEL=INFO
WATCHDOG_LOG_MAX_SIZE_MB=10
WATCHDOG_LOG_ROTATIONS=5
```

```bash
sudo tail -f /opt/docker-watchdog/log/monitoring.log
sudo tail -f /opt/docker-watchdog/log/watchdog.log
```

## Watchtower integration

Docker Watchdog coordinates with Watchtower lifecycle hooks. The pre-update hook creates a per-container maintenance marker; the post-update hook removes it. While a valid marker exists, down alerts and automatic recovery are suppressed for that container.

Enable `WATCHTOWER_LIFECYCLE_HOOKS=true`. Each target container needs the lifecycle labels, hook script and shared maintenance directory described in the [Watchtower integration guide](docs/FEATURES.md#watchtower-update-coordination).

**Trust boundary:** the maintenance directory is shared writable state. Mount it only into trusted containers. A container with write access can create or remove markers; validation and expiry reduce stale or accidental state but do not authenticate a malicious writer.

## CLI reference

| Command | Description |
|---|---|
| `docker-watchdog help` | Display CLI help. |
| `docker-watchdog status` | Show project root, configuration and output status. |
| `docker-watchdog version` | Display installed version. |
| `docker-watchdog check` | Run one monitoring and recovery check. |
| `docker-watchdog notify-test [log\|ntfy\|smtp\|all]` | Test event-message delivery. |
| `docker-watchdog report-test [log\|ntfy\|smtp\|all]` | Test placeholder daily-report delivery. |
| `docker-watchdog broker-install` | Explicitly install/update the privileged Docker action broker (requires root). |
| `docker-watchdog broker-uninstall` | Explicitly remove the broker and only installer-created account resources (requires root). |

For a system installation, use the dedicated `docker-watchdog` runtime account for scheduled monitoring. Administrative CLI operations may require root. The broker authorizes its configured client UID; do not run monitoring checks as an unrelated npm user.

## Scheduling

The system installer configures either systemd, cron or no automatic schedule. Do not enable both systemd and cron. The selected scheduler invokes `/usr/local/bin/docker-watchdog` against the shared `/opt/docker-watchdog` project root.

## Container deployment

A non-root container image and hardened Compose example are available. The prebuilt image is intended to be distributed through [Docker Hub](https://hub.docker.com/r/maralexofficial/docker-watchdog); automated publication is pending. Until the first published image is available, build it locally from this repository. The image does not contain Docker CLI/daemon or the host Docker socket. Its internal project/data root is `/opt/docker-watchdog`; persistent host directories and the broker socket are mounted explicitly.

See [Container deployment](docs/CONTAINER.md) for both prebuilt-image and local-build instructions, host broker identity, UID/GID mapping, read-only socket bind mount, persistent data paths, upgrade procedure and security limitations.

## Uninstallation

Use the common system uninstaller:

```bash
sudo docker-watchdog-uninstall
```

It removes the shared project root, scheduler, CLI links and broker resources only after explicit `REMOVE` confirmation. This includes `.env` credentials, logs and runtime state. Docker containers, images, volumes and Docker daemon configuration are not modified.

## Development and releases

Run the test suite:

```bash
./tests/run.sh
bash tests/npm-cli.sh
npm pack --dry-run
```

CI validates Bash syntax, ShellCheck, smoke and integration tests, security regressions, Docker and Watchtower lifecycle mocks, SMTP delivery mocks, installer behavior and npm package contents.

Releases are tag-driven. Ordinary pushes to `main` do not publish npm packages or create releases. Follow [docs/RELEASING.md](docs/RELEASING.md) for trusted publishing, protected environments and version-tag rules.

## Documentation

- [Canonical paths and migration contract](docs/PATHS.md)
- [Configuration reference](docs/CONFIGURATION.md)
- [Shared architecture](docs/ARCHITECTURE.md)
- [Persistence, backup and restore](docs/PERSISTENCE.md)
- [Container deployment](docs/CONTAINER.md)
- [Docker access security architecture](docs/SECURITY-ARCHITECTURE.md)
- [Features and operating guide](docs/FEATURES.md)
- [Release and supply-chain process](docs/RELEASING.md)
- [Repository audit](docs/REPOSITORY-AUDIT.md)

## License

MIT. See [LICENSE](LICENSE).
