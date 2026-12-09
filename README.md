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
- Three complete installation methods: system installer, npm global installation and Docker setup assistant.
- Restricted Docker action broker; the Watchdog runtime never receives the Docker socket.

## Requirements
- Linux, Bash, Python 3 and access to the Docker Engine through the restricted broker.
- curl when ntfy or SMTP delivery is enabled.
- Node.js 22 or newer for npm global installation.
- Docker Engine and Docker Compose v2 for the container installation.

## Installation

Docker Watchdog supports exactly three installation methods. Each method performs a complete setup, including the restricted Docker broker. Choose one deployment method per host.

### 1. System installation (recommended)

Run the one-command installer:

```bash
curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/install.sh | sudo bash
```

The installer creates the canonical host installation at `/opt/docker-watchdog`, configures the restricted broker, creates the runtime account and registers the CLI. During setup, choose one scheduler:

- systemd timer (recommended): starts after boot and runs a check every minute.
- Cron: installs `/etc/cron.d/docker-watchdog`.
- Manual: installs the command without recurring execution.

Git is not required. Existing `.env` configuration and runtime data are preserved during reinstallation.

### Updating an existing installation

Use the updater, not the installer, to move an installed host to a new version:

```bash
curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/update.sh | sudo bash
```

`update.sh` shows the installed version and the new version, refuses when the host is already up to date, refuses a downgrade unless `--allow-downgrade` is given, backs up `.env`, `VERSION` and the previous program files under `/opt/docker-watchdog/backup/<timestamp>/`, leaves `.env` and the scheduler untouched, restarts the restricted broker explicitly (a re-run of `install.sh` alone would leave the old broker code running), and verifies the update with a real `docker-watchdog check`. If verification fails, the update reports the backup location for a manual restore.

Re-running `install.sh` on a host that already has an installation is refused and points at `update.sh` instead. Set `DOCKER_WATCHDOG_ALLOW_REINSTALL=true` only for an explicit full reinstall. For reproducible deployments, pin the updater to a full commit SHA rather than mutable `main`, the same way as the installer (see [reproducible installer source selection](docs/RELEASING.md#reproducible-installer-source-selection)).

After installation:

```bash
sudo docker-watchdog status
sudo nano /opt/docker-watchdog/.env
sudo docker-watchdog check
```

For reproducible deployments, pin the installer to a full commit SHA rather than mutable `main`. See [reproducible installer source selection](docs/RELEASING.md#reproducible-installer-source-selection).

### 2. npm global installation

The npm installation is a complete system installation, not merely a CLI launcher. Its privileged `postinstall` runs the same canonical system installer, creating the runtime, broker, configuration, CLI and scheduler.

```bash
sudo npm install --global @maralexofficial/docker-watchdog@1.2.1
```

Run it as root (for example with `sudo`); the package intentionally refuses an unprivileged installation because broker and system-service setup require administrative privileges. You do not need to run `install.sh` separately after a successful npm installation.

The npm and system methods share the same canonical root, `.env`, broker, runtime account and scheduler. Do not install both independently on the same host. Use the common system uninstaller:

```bash
sudo docker-watchdog-uninstall
```

### 3. Docker container installation

The Docker setup assistant prepares the complete host-side broker, dedicated client identity, configuration, persistent directories, Compose deployment and application container. It requires a Linux host with Docker Engine and the Docker Compose v2 plugin.

Clone the repository and run the assistant:

```bash
git clone https://github.com/maralexofficial/docker-watchdog.git
cd docker-watchdog
sudo bash docker-setup.sh
```

The assistant builds the application image from the checked-out source and starts the Compose deployment. Review the generated configuration before enabling notification delivery:

```bash
sudo nano /opt/docker-watchdog-container/.env
sudo docker compose --env-file /opt/docker-watchdog-container/.container.env \
  -f /opt/docker-watchdog-container/compose.container.yml ps
```

The application container runs non-root and receives only the restricted broker socket. It never receives `/var/run/docker.sock`. The Docker deployment uses its own host data root at `/opt/docker-watchdog-container`; it is independent of the system/npm installation root.

Remove this deployment with:

```bash
sudo docker-watchdog-container-uninstall
```

The uninstaller requires the exact confirmation `REMOVE`. It removes the Compose deployment and resources owned by this installation; it does not delete unrelated Docker images or volumes.

See the complete [Container deployment guide](docs/CONTAINER.md) for security boundaries, persistence, upgrades, and removal.

## Canonical installation paths

The system and npm installation methods share the canonical host layout below. The Docker deployment uses the separate container-installation root described afterward.

| Purpose | Canonical host path |
|---|---|
| Project, configuration, state and logs | `/opt/docker-watchdog/` |
| Docker deployment project, configuration, state and logs | `/opt/docker-watchdog-container/` |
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

- **Host system/npm:** use the canonical host layout above. Both methods create the same complete system runtime and must not be installed independently on the same host.
- **Development checkout:** the executable resolves its project root from the checkout location. Keep development configuration in that checkout's `.env`; do not confuse this with the production host layout.
- **Container deployment:** `/opt/docker-watchdog` is the container-internal project/data mount point. It is a separate filesystem namespace, not another host installation root. The broker socket is bind-mounted from the host at the same socket path.
- **Overrides:** `DOCKER_WATCHDOG_INSTALL_DIR`, `DOCKER_WATCHDOG_BIN_DIR` and related installer overrides are intended for isolated tests. Production installation and removal enforce the canonical paths.

See [the authoritative path and migration contract](docs/PATHS.md) before changing any paths or migrating an existing host.

## Configuration

The system and npm installers create `/opt/docker-watchdog/.env` from `.env.example`. The Docker setup assistant creates `/opt/docker-watchdog-container/.env`. Keep each configuration file private; it may contain notification credentials.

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

For a system installation, use the dedicated `docker-watchdog` runtime account for scheduled monitoring. Administrative CLI operations may require root. The broker authorizes its configured client UID and root; do not run monitoring checks as an unrelated npm user.

## Scheduling

The system installer configures either systemd, cron or no automatic schedule. Do not enable both systemd and cron. The selected scheduler invokes `/usr/local/bin/docker-watchdog` against the shared `/opt/docker-watchdog` project root.

## Container deployment

The Docker setup assistant builds and starts a hardened, non-root application container from the checked-out source. Release workflows separately publish versioned images to [Docker Hub](https://hub.docker.com/r/maralexofficial/docker-watchdog) after validation. The image does not contain Docker CLI/daemon or the host Docker socket. Its internal project/data root is `/opt/docker-watchdog`; persistent host directories and the broker socket are mounted explicitly.

See [Container deployment](docs/CONTAINER.md) for the setup assistant, host broker identity, UID/GID mapping, restricted socket bind mount, persistent data paths, upgrade procedure and security limitations.

## Uninstallation

System and npm installations share the same uninstaller:

```bash
sudo docker-watchdog-uninstall
```

The Docker installation has its own uninstaller:

```bash
sudo docker-watchdog-container-uninstall
```

Both require the exact confirmation `REMOVE`. The system/npm uninstaller removes the shared host project, scheduler, CLI links and owned broker resources, including `.env` credentials, logs and runtime state. The Docker uninstaller stops and removes its Compose deployment and only resources proven to belong to that installation. Neither path removes unrelated Docker images or volumes.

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
