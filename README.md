# Docker Watchdog

A lightweight, modular Bash application that monitors Docker containers, reports state changes and performs bounded automatic recovery. Docker Watchdog coordinates with Watchtower lifecycle updates and provides local event logging, ntfy notifications and SMTP email.

It is designed for Linux hosts and complements Docker and Watchtower; it does not replace either service.

## Contents
- [Features](#features)
- [Requirements](#requirements)
- [Installation](#installation)
- [Configuration](#configuration)
- [Docker labels](#docker-labels)
- [Notifications and reports](#notifications-and-reports)
- [Logging](#logging)
- [Watchtower integration](#watchtower-integration)
- [CLI reference](#cli-reference)
- [Scheduling](#scheduling)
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
- Safer configuration parsing, protected credentials, atomic npm config migration and guarded uninstall operations.

## Requirements
- Linux, Bash, Python 3 and access to the Docker Engine through the restricted broker. The Watchdog process does not access the Docker socket directly.
- curl when ntfy or SMTP delivery is enabled.
- Node.js 22 or newer for the npm distribution.

All installation methods use the same canonical project root: `/opt/docker-watchdog`. The global npm package is an alternative CLI/runtime distribution, not a separate per-user data layout. It delegates to an existing system installation when the system installer owns that root.

## Installation

### Recommended: system installer
The installer downloads the project, creates the project root, prepares a private .env file and registers the CLI:

```bash
curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/install.sh | sudo bash
```

The default project root is /opt/docker-watchdog and the command is /usr/local/bin/docker-watchdog. During setup, choose one scheduling mode:
- systemd timer (recommended): starts after boot and runs a check every minute.
- Cron: installs /etc/cron.d/docker-watchdog.
- Manual: installs the command without recurring execution.

Git is not required. Existing .env configuration and runtime data are preserved during reinstallation.

After installation:

```bash
sudo docker-watchdog status
sudo nano /opt/docker-watchdog/.env
sudo docker-watchdog check
```

For reproducible deployments, pin the installer to a full commit SHA rather than mutable main. See [reproducible installer source selection](docs/RELEASING.md#reproducible-installer-source-selection).

### Alternative: global npm package

The npm package uses the same canonical project root and broker as the system installer. Install the package globally, then initialize the shared project root from the repository installer (the installer detects and preserves an existing npm package):

```bash
sudo npm install --global @maralexofficial/docker-watchdog@1.0.0
curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/install.sh | sudo bash
```

Both methods use:
- Project, configuration, state and logs: `/opt/docker-watchdog`
- CLI: `/usr/local/bin/docker-watchdog`
- Broker program: `/usr/libexec/docker-watchdog/broker.py`
- Broker socket: `/run/docker-watchdog/broker.sock`
- systemd units: `/etc/systemd/system/docker-watchdog*.service` and `docker-watchdog.timer`

The npm launcher defaults to `/opt/docker-watchdog`. When the system installer owns that directory, the npm command delegates to its installed runtime instead of creating a second project tree. Do not set `DOCKER_WATCHDOG_HOME` or `XDG_DATA_HOME` to a different location for a production installation.

The system installer remains responsible for creating the restricted broker, the dedicated runtime account and the selected scheduler. Installing or updating the npm package does not independently create another broker or timer. Use the same system uninstaller for either distribution.

### Container image (P3)

A non-root container image and hardened Compose example are available for the container deployment profile. The image is built locally from this repository; it does not contain Docker CLI/daemon or the host Docker socket.

See [Container deployment](docs/CONTAINER.md) for the required host broker identity, UID/GID mapping, read-only socket bind mount, persistent data paths, upgrade procedure and security limitations.

Build and start from the repository root after completing the host broker setup:

```bash
cp docker/container.env.example .container.env
# Set WATCHDOG_BROKER_GID in .container.env to the host docker-watchdog group GID.
docker compose --env-file .container.env -f compose.container.yml up --build -d
```

The example requires rootful Docker without user-namespace remapping. The broker authorizes the container's host-visible UID through SO_PEERCRED; follow the deployment guide before starting it.

### Alternative: npm
```bash
npm install --global @maralexofficial/docker-watchdog
docker-watchdog help
```

On first launch, npm creates a private project root and .env directly inside it:
- Default: ~/.local/share/docker-watchdog
- If set: $XDG_DATA_HOME/docker-watchdog
- Custom: set DOCKER_WATCHDOG_HOME

The npm launcher does not install systemd or cron scheduling. Run npm commands as the installing user; each user has a separate project root. Node.js 22 or newer is required. Docker monitoring additionally requires one explicit privileged broker setup; npm installation and updates never invoke sudo automatically.

After the first npm launch, install the restricted broker once (replace the data path if DOCKER_WATCHDOG_HOME is customized):

```bash
sudo env DOCKER_WATCHDOG_HOME="$HOME/.local/share/docker-watchdog" DOCKER_WATCHDOG_CLIENT_USER="$USER" docker-watchdog broker-install
```

The account is added to the dedicated `docker-watchdog` socket group. Log out and back in before running checks so the new group membership is active. Run `broker-install` again only when you intentionally want to update the privileged broker.

On startup, the launcher appends missing settings from the packaged .env.example without overwriting existing values or unknown legacy settings. Before migration, it creates a private backup and replaces the file atomically. The .env and backup use mode 0600.

### Installation paths
| Installation | Project root | Configuration |
|---|---|---|
| System | /opt/docker-watchdog | /opt/docker-watchdog/.env |
| npm (default) | ~/.local/share/docker-watchdog | ~/.local/share/docker-watchdog/.env |
| Development checkout | Repository directory | .env in repository root |

The .env file always resides directly inside the project root. Keep it private; it may contain notification credentials.

## Configuration
The default configuration enables monitoring and both local log outputs. ntfy and SMTP are disabled.

For a development checkout:

```bash
cp .env.example .env
chmod 600 .env
```

Edit the project-root .env to configure monitoring, recovery, logging and notification integrations. Configuration is parsed as data; it is not executed as shell code.

See the [configuration reference](docs/CONFIGURATION.md) for all settings, defaults, validation rules and authentication options.

## Docker labels
Add labels to each Compose service that should be monitored:

```yaml
services:
  app:
    image: your-image:latest
    labels:
      watchdog.enable: "true"
      watchdog.restart: "true"
```

- watchdog.enable=true includes the container in monitoring.
- watchdog.restart=true opts it into automatic recovery.
- Omit watchdog.restart or set it to false to monitor and notify without automatic restarts.

Label names can be changed with WATCHDOG_LABEL and WATCHDOG_RESTART_LABEL. Recreate containers after changing labels.

## Notifications and reports
The three independent event outputs are:
1. Monitoring event log (enabled by default).
2. ntfy over HTTP (optional).
3. SMTP email (optional).

ntfy and SMTP can be enabled independently or together. Configure credentials only in the project-root .env.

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

ntfy supports either a bearer token or Basic Auth (username and password). SMTP supports STARTTLS, implicit TLS or unencrypted transport for trusted networks only.

### Daily reports
The daily report aggregates persisted events and durations for the report day, includes per-container totals and a current status snapshot, and is sent after WATCHDOG_DAILY_REPORT_TIME in WATCHDOG_TIMEZONE. The report is marked sent only after all enabled outputs succeed; a later check retries failed delivery. Event journals are retained for 90 days and cleaned after successful report delivery.

### Test delivery
```bash
sudo docker-watchdog notify-test
sudo docker-watchdog notify-test log
sudo docker-watchdog notify-test ntfy
sudo docker-watchdog notify-test smtp
sudo docker-watchdog notify-test all

sudo docker-watchdog report-test
sudo docker-watchdog report-test log
sudo docker-watchdog report-test ntfy
sudo docker-watchdog report-test smtp
sudo docker-watchdog report-test all
```

For npm, omit sudo. Without an argument, each command tests all enabled outputs. A selected disabled output is an error. Both commands return non-zero if any requested delivery fails. report-test uses clearly marked placeholder data and does not alter real report history or sent state.

## Logging
Two logs are maintained independently inside the project root:

| Log | Default path | Purpose |
|---|---|---|
| Monitoring event log | log/monitoring.log | Same rendered event message body sent to ntfy and SMTP; container events include the container name. |
| Application log | log/watchdog.log | Technical diagnostics with DEBUG, INFO, WARN and ERROR levels. |

Both are enabled by default and can be disabled independently. Each has separate size and retention settings; defaults are 10 MiB and five rotated files, in addition to the active file.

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

See [logging architecture and configuration](docs/CONFIGURATION.md#logging-architecture).

## Watchtower integration
Docker Watchdog coordinates with Watchtower lifecycle hooks. The pre-update hook creates a per-container maintenance marker; the post-update hook removes it. While a valid marker exists, down alerts and automatic recovery are suppressed for that container.

Enable WATCHTOWER_LIFECYCLE_HOOKS=true. Each target container needs the lifecycle labels, hook script and shared maintenance directory described in the [Watchtower integration guide](docs/FEATURES.md#watchtower-update-coordination).

**Trust boundary:** the maintenance directory is shared writable state. Mount it only into trusted containers. A container with write access can create or remove markers; validation and expiry reduce stale or accidental state but do not authenticate a malicious writer.

## CLI reference
| Command | Description |
|---|---|
| docker-watchdog help | Display CLI help. |
| docker-watchdog status | Show project root, configuration and output status. |
| docker-watchdog version | Display installed version. |
| docker-watchdog check | Run one monitoring and recovery check. |
| docker-watchdog notify-test [log\|ntfy\|smtp\|all] | Test event-message delivery. |
| docker-watchdog report-test [log\|ntfy\|smtp\|all] | Test placeholder daily-report delivery. |
| `docker-watchdog broker-install` | Explicitly install or update the privileged Docker action broker (requires root). |
| `docker-watchdog broker-uninstall` | Explicitly remove the broker and only installer-created account resources (requires root). |

For a system installation, commands generally require root because the scheduler needs Docker daemon access:

```bash
sudo docker-watchdog status
sudo docker-watchdog check
```

For either distribution, use the same system account and commands shown above. The broker authorizes the dedicated `docker-watchdog` runtime account; do not run monitoring checks as an unrelated npm user.

## Scheduling
The system installer configures either systemd or cron. Do not enable both for one installation.

The systemd timer or cron scheduler is configured by the common system installer for both distributions. Do not create a second scheduler manually. The selected scheduler always invokes `/usr/local/bin/docker-watchdog` with the shared `/opt/docker-watchdog` project root.

## Uninstallation
Use the common system uninstaller regardless of whether the runtime was initially installed from the source installer or the npm distribution:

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

Releases are tag-driven. The release workflow validates versions, reruns tests, builds source and npm archives, generates SHA-256 checksums, stages the npm package with provenance through Trusted Publishing and creates a GitHub Release. A maintainer must review and explicitly approve the npm stage with 2FA before the package version becomes publicly available. Ordinary pushes to main do not create releases or publish npm packages.

Do not publish manually with a long-lived npm token. Follow [docs/RELEASING.md](docs/RELEASING.md) to configure npm Trusted Publishing, the protected GitHub environment and version-tag rules.

## Documentation
- [P4 persistence](docs/PERSISTENCE.md) — persistent mount contract, backup/restore and recovery safety.
- [P3 completion report](docs/P3-COMPLETION.md) — delivered image/runtime scope, CI acceptance and target-host deployment limitations.
- [P6 completion report](docs/P6-COMPLETION.md) — broker security regression coverage and CI acceptance.
- [Container deployment](docs/CONTAINER.md) — non-root image, broker socket mapping, Compose deployment, upgrades and limitations.
- [Shared architecture](docs/ARCHITECTURE.md) — common system, npm and container deployment model, trust boundaries, runtime lifecycle and phase boundaries.
- [Docker access security architecture](docs/SECURITY-ARCHITECTURE.md) — broker trust boundaries, allowed actions, installation and verification.
- [Configuration reference](docs/CONFIGURATION.md) — settings, validation, ntfy, SMTP and log rotation.
- [Features and operating guide](docs/FEATURES.md) — monitoring, recovery, reports, Watchtower, CLI, scheduling and troubleshooting.
- [Release and supply-chain process](docs/RELEASING.md) — trusted publishing, tag protection and reproducible installation.
- [Repository audit](docs/REPOSITORY-AUDIT.md) — security and architecture audit.

## License
MIT. See [LICENSE](LICENSE).
