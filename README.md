# Docker Watchdog

A modular Bash-based Docker container watchdog with Docker, Watchtower and generic ntfy HTTP integrations.

## Installation

The primary and recommended installation method is the official Bash installer (`install.sh`). The npm package is an alternative for users who prefer managing command-line tools through npm.

### Primary installation: install.sh

The recommended installer needs only one command. It downloads Docker Watchdog, creates the installation directory, prepares a secure configuration file and registers the `docker-watchdog` command.

```bash
curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/install.sh | sudo bash
```

The installer uses `/opt/docker-watchdog` for the project and `/usr/local/bin/docker-watchdog` for the command. It requires Linux, Bash, curl and tar. Git is not required.

The installer automatically:

1. Downloads the latest code from the repository's `main` branch.
2. Creates `/opt/docker-watchdog`.
3. Creates `.env` from `.env.example` if no configuration exists.
4. Restricts the configuration permissions to `0600`.
5. Registers `docker-watchdog` and `docker-watchdog-uninstall`.
6. Configures the selected scheduler and checks for the Docker CLI.

Existing `.env` configuration and runtime data in `var/` are preserved when the installer is run again. The installer refuses to overwrite unrelated commands already present in `/usr/local/bin`.

During installation, choose one scheduling method:

- **systemd timer (recommended):** a `Type=oneshot` service runs every minute. The timer starts automatically after boot and is persistent across downtime. Check it with `sudo systemctl status docker-watchdog.timer`; inspect runs with `sudo journalctl -u docker-watchdog.service`.
- **Cron:** installs `/etc/cron.d/docker-watchdog` and runs one check per minute.
- **No schedule:** monitoring can be started manually with `sudo docker-watchdog check`.

On systems with systemd, it is the default selection. In non-interactive installations, the installer selects systemd when active, otherwise cron when available, otherwise no schedule. Only one scheduler is configured.

After installation, review the generated configuration:

```bash
sudo nano /opt/docker-watchdog/.env
sudo docker-watchdog status
sudo docker-watchdog help
```

The configuration file is always `.env` directly in the project root. Runtime state, lock, maintenance markers and logs are stored under `var/` by default.

### Complete removal

The uninstaller removes the complete system installation, including the project directory, `.env` credentials, runtime state, logs, systemd units or cron entry, and command links. It does not modify Docker containers, images, volumes or Docker configuration.

```bash
sudo docker-watchdog-uninstall
```

**Destructive confirmation is mandatory:** you must type `REMOVE` before anything is deleted. If the confirmation does not match, no files are removed. This operation is irreversible; back up `.env` first if you may need it later.

### Run the installer from an existing checkout

If you have already cloned the repository, you can run the same installer locally:

```bash
sudo ./install.sh
```

Optional environment variables for maintainers and advanced installations:

- `DOCKER_WATCHDOG_INSTALL_DIR`: project installation directory (default: `/opt/docker-watchdog`).
- `DOCKER_WATCHDOG_BIN_DIR`: command directory (default: `/usr/local/bin`).
- `DOCKER_WATCHDOG_REF`: GitHub branch used by the online installer (default: `main`).

## Alternative installation: npm

## npm installation

The npm package uses a small Node.js launcher to invoke the existing Bash implementation. It does not reimplement Docker operations in Node.js.

Requirements:
- Linux
- Node.js 22 or newer
- Bash
- Docker CLI and access to the Docker daemon for monitoring
- `curl` when ntfy notifications are enabled

Install globally:

```bash
npm install --global @maralexofficial/docker-watchdog
docker-watchdog help
```

On first launch, the CLI creates a private npm project root at `~/.local/share/docker-watchdog` (directory mode `0700`). The Bash runtime components, `.env.example` and `VERSION` are linked into this directory from the npm package. The configuration is always `~/.local/share/docker-watchdog/.env` (mode `0600`) — directly in this npm project root. A first-run `docker-watchdog check` is deliberately stopped with exit code `2` so you can review the generated configuration before any container recovery can run. Edit that file before enabling ntfy or automatic recovery:

```bash
nano ~/.local/share/docker-watchdog/.env
chmod 600 ~/.local/share/docker-watchdog/.env
docker-watchdog status
docker-watchdog check
```

Runtime state, lock files, maintenance markers and logs are stored below the same npm project root. The npm package itself remains in the global npm directory and is not used for mutable state. If `XDG_DATA_HOME` is set, the npm project root becomes `$XDG_DATA_HOME/docker-watchdog`. For isolated tests or a deliberate alternative project location, `DOCKER_WATCHDOG_HOME` selects the project root; `.env` still always lives directly inside that root.

The npm installation does not create a systemd service, cron job, or monitoring schedule. It does not start the watchdog or change Docker configuration. It runs under the installing user's account; do not use `sudo` for the npm uninstaller.

### Complete npm removal

Use the dedicated uninstaller:

```bash
docker-watchdog-uninstall
```

It displays the npm project root and asks you to type `REMOVE`. Only after the exact confirmation does it uninstall the global npm package and delete the npm project root, including `.env`, logs and runtime state. If npm cannot uninstall the package, the project data is kept. A missing or incorrect confirmation removes nothing.

The uninstaller must be run as the same user who installed the global npm package, so it targets the correct home directory and npm global prefix. If you only run `npm uninstall --global @maralexofficial/docker-watchdog`, npm removes the package but intentionally leaves the project data behind.

The npm installation does not configure or remove the system-wide `install.sh` installation. If both installation methods were used, remove each one separately with its corresponding uninstaller.

After installation, the operational command is always `docker-watchdog`, regardless of whether it was installed from the Git checkout or npm.

## Configuration and security

`.env` uses shell-compatible `KEY=value` assignments and is sourced by Bash. Only trusted administrators should be able to modify it. Keep credentials out of Git and use `chmod 600 .env`.

## ntfy notifications

ntfy uses the generic HTTP transport through `curl`; no personal `ntfy-send` script or extra client is required. Set `NTFY_ENABLED=true`, the server and topic, then choose one authentication method:

- **Access token:** set `NTFY_TOKEN`.
- **Basic Auth:** set both `NTFY_USERNAME` and `NTFY_PASSWORD`.

Do not configure both methods. Basic Auth requires both values. The server setting must be an HTTP(S) origin (for example `https://ntfy.example.com`); the topic may contain letters, numbers, underscores and hyphens. The transport uses the configured timeout, fails on HTTP error responses and does not print credentials.

Example:

```dotenv
NTFY_ENABLED=true
NTFY_SERVER=https://ntfy.sh
NTFY_TOPIC=docker-monitoring
NTFY_TOKEN=replace-with-your-token
NTFY_PRIORITY=4
NTFY_TAGS=warning
NTFY_TIMEOUT=10
WATCHDOG_DAILY_REPORT_TIME=20:00
```

## Daily status report

When ntfy is enabled, the watchdog sends one daily status report on the first successful check at or after `WATCHDOG_DAILY_REPORT_TIME` (default: `20:00`, using `WATCHDOG_TIMEZONE`). If sending fails, the date is not marked as sent and the next check retries. The sent date is persisted in the watchdog state directory, so process restarts do not create duplicate reports. When ntfy is disabled, no report is marked as sent.

The report includes the current check's counts for running, down, unknown/starting and Watchtower-maintenance containers, plus restart attempts and exhausted recovery policies. The watchdog does not create a scheduler; run `docker-watchdog check` from your existing scheduler or monitoring loop.

## Monitoring and recovery

Containers with `watchdog.enable=true` are monitored. A container with `watchdog.restart=true` is eligible for automatic recovery when it is down or unhealthy.

Recovery is bounded and rate-limited:
- `WATCHDOG_RESTART_MAX_ATTEMPTS` controls the maximum consecutive automatic restart attempts (default: `3`).
- `WATCHDOG_RESTART_COOLDOWN` controls the minimum interval between attempts in seconds (default: `300`).
- Attempt count and last-attempt timestamp are persisted in the watchdog state directory.
- A successful recovery or an independently observed running state resets the counter.
- Once the limit is reached, automatic restarts are paused for that container until it is observed running again. The down alert is sent only on the transition into the down state.

The restart policy is independent per container. Set `watchdog.restart=false` or omit the label to disable automatic restarts while retaining monitoring and alerts.

## Docker integration

All Docker CLI communication is isolated in `src/integrations/docker/docker.sh`. The adapter provides daemon checks, monitored-container listing, container inspection, label lookup and restart operations. Set `WATCHDOG_DOCKER_BIN` to an alternate Docker-compatible executable for controlled environments and tests; the default is `docker`.

## Watchtower integration

Docker Watchdog uses Watchtower lifecycle hooks to identify an update that is actually about to happen. It does not interpret every Docker `stop` or `die` event as a Watchtower update.

Enable hooks on the Watchtower service:

```yaml
environment:
  WATCHTOWER_LIFECYCLE_HOOKS: "true"
```

The Watchdog and each target container must mount the same writable maintenance volume. The Watchdog sees it at `WATCHDOG_MAINTENANCE_DIR`; the target container may mount that same volume at another path. Example:

```yaml
services:
  watchdog:
    environment:
      WATCHDOG_MAINTENANCE_DIR: /var/lib/docker-watchdog/maintenance
      WATCHDOG_MAINTENANCE_TIMEOUT: "900"
    volumes:
      - watchdog-maintenance:/var/lib/docker-watchdog/maintenance

  app:
    volumes:
      - watchdog-maintenance:/run/docker-watchdog-maintenance
    labels:
      watchdog.enable: "true"
      watchdog.restart: "true"
      com.centurylinklabs.watchtower.lifecycle.pre-update: ": > /run/docker-watchdog-maintenance/app.pre-update"
      com.centurylinklabs.watchtower.lifecycle.post-update: "rm -f /run/docker-watchdog-maintenance/app.pre-update"

  watchtower:
    environment:
      WATCHTOWER_LIFECYCLE_HOOKS: "true"

volumes:
  watchdog-maintenance:
```

Replace `app` in the marker filename with a unique, filesystem-safe key. It must match the Docker container name after Docker Watchdog normalizes it (slashes and unsupported characters become underscores). The pre-update hook creates the marker immediately before Watchtower stops the old container. The post-update hook removes it after the replacement starts.

While a valid marker exists, Docker Watchdog suppresses alerts and automatic restarts for that container. If the post-update hook does not run, the marker expires after `WATCHDOG_MAINTENANCE_TIMEOUT` seconds (default: `900`). Expired markers are removed and logged. The shared directory must be writable by the user running the lifecycle hooks and readable by the Watchdog process.

Important limitations:
- Watchtower lifecycle hooks must be enabled explicitly.
- Hooks execute inside the monitored container and require a working `/bin/sh`.
- Watchtower cannot run lifecycle hooks for a container that is not running. Stopped containers therefore cannot be protected by this hook-based mechanism.
- If the shared volume or hook labels are missing, Watchdog cannot confirm that an update is in progress and will use its normal monitoring behavior.
- Watchtower's own enable label (`com.centurylabs.watchtower.enable`) is separate from the Watchdog label (`watchdog.enable`).

## npm package publication

The package is scoped as `@maralexofficial/docker-watchdog` and is configured for public publication. The npm account must own the `@maralexofficial` scope (or be authorized to publish to it).

Maintainers should validate the package before publishing:

```bash
npm login
npm whoami
bash tests/run.sh && bash tests/npm-cli.sh
npm pack --dry-run
npm publish --access public
```

npm requires two-factor authentication for publishing, or an appropriately configured granular access token. Do not commit npm tokens or credentials. See the [npm scoped-package publishing guide](https://docs.npmjs.com/creating-and-publishing-scoped-public-packages/).

## Development

Run the complete test suite with `bash tests/run.sh && bash tests/npm-cli.sh` (Bash smoke, recovery, report and Node.js launcher tests). `npm pack --dry-run` validates the distributable package contents before release.

P1 introduced project-local configuration, bootstrap and CLI. P1.1 added GitHub Actions CI. P2 extracts shared core services. P3 isolates Docker communication behind a tested integration adapter. P4 adds explicit Watchtower lifecycle coordination. P5 adds bounded monitoring and recovery. P6 hardens ntfy delivery, adds reliable daily reports and standardizes the global `docker-watchdog` command. P7 adds npm distribution and release QA. P8 adds a guided one-command Linux installer.

## License

MIT. See [LICENSE](LICENSE).
