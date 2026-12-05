# Docker Watchdog

A modular Bash-based Docker container watchdog with Docker, Watchtower and generic ntfy HTTP integrations.

## Installation

Clone the repository into its permanent directory. The configuration and runtime data stay alongside the Bash project; installing the command only registers a symlink in your PATH.

```bash
sudo mkdir -p /opt/docker-watchdog
sudo chown "$USER":"$USER" /opt/docker-watchdog
git clone https://github.com/maralexofficial/docker-watchdog.git /opt/docker-watchdog
cd /opt/docker-watchdog
cp .env.example .env
chmod 600 .env
sudo ./install.sh
```

The one-time installer registers `docker-watchdog` in `/usr/local/bin`. It refuses to overwrite an existing non-symlink command or a symlink pointing to another target. It does not create a service, schedule a job, or start monitoring.

After installation, **the only operational command is `docker-watchdog`**:

```bash
docker-watchdog help
docker-watchdog version
docker-watchdog status
docker-watchdog check
```

Set `DOCKER_WATCHDOG_ENV=/path/to/.env` to override the project-local configuration path. The default `.env` file remains in the repository directory. Runtime state, lock, maintenance markers and logs are stored under `var/` by default.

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
- Watchtower's own enable label (`com.centurylinklabs.watchtower.enable`) is separate from the Watchdog label (`watchdog.enable`).

## npm distribution

The architecture remains Bash-first. A later packaging milestone will provide a Node.js CLI launcher and publish the Bash runtime as an npm package. npm will distribute and invoke the existing implementation; it will not replace Docker communication with a second implementation. The npm package will be designed to install without silently changing system configuration or starting services.

## Development

P1 introduced project-local configuration, bootstrap and CLI. P1.1 added GitHub Actions CI. P2 extracts shared core services. P3 isolates Docker communication behind a tested integration adapter. P4 adds explicit Watchtower lifecycle coordination. P5 adds bounded monitoring and recovery. P6 hardens ntfy delivery, adds reliable daily reports and standardizes the global `docker-watchdog` command. npm packaging and publication remain a separate release milestone.

## License

MIT. See [LICENSE](LICENSE).
