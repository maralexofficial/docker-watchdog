# Docker Watchdog

A modular Bash-based Docker container watchdog.

## Installation

Clone the repository into its permanent directory. The configuration is stored directly in that directory as `.env`.

```bash
sudo mkdir -p /opt/docker-watchdog
sudo chown "$USER":"$USER" /opt/docker-watchdog
git clone https://github.com/maralexofficial/docker-watchdog.git /opt/docker-watchdog
cd /opt/docker-watchdog
cp .env.example .env
chmod 600 .env
sudo ln -s /opt/docker-watchdog/bin/watchdog /usr/local/bin/watchdog
```

Runtime state, lock, maintenance markers and log files are stored under `var/` by default.

## CLI

```bash
watchdog help
watchdog version
watchdog status
watchdog check
```

Set `DOCKER_WATCHDOG_ENV=/path/to/.env` to override the project-local configuration path.

## Configuration and security

`.env` uses shell-compatible `KEY=value` assignments and is sourced by Bash. Only trusted administrators should be able to modify it. Keep credentials out of Git and use `chmod 600 .env`.

ntfy uses a generic HTTP client and does not depend on a personal `ntfy-send` executable.

## Monitoring and recovery

Containers with `watchdog.enable=true` are monitored. A container with `watchdog.restart=true` is eligible for automatic recovery when it is down or unhealthy.

Recovery is bounded and rate-limited:
- `WATCHDOG_RESTART_MAX_ATTEMPTS` controls the maximum consecutive automatic restart attempts (default: `3`).
- `WATCHDOG_RESTART_COOLDOWN` controls the minimum interval between attempts in seconds (default: `300`).
- Attempt count and last-attempt timestamp are persisted in the watchdog state directory, so restarting the watchdog process does not reset the recovery limit.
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

While a valid marker exists, Docker Watchdog suppresses alerts and automatic restarts for that container. If the post-update hook does not run, the marker expires after `WATCHDOG_MAINTENANCE_TIMEOUT` seconds (default: 900). Expired markers are removed and logged. The shared directory must be writable by the user running the lifecycle hooks and readable by the Watchdog process.

Important limitations:
- Watchtower lifecycle hooks must be enabled explicitly.
- Hooks execute inside the monitored container and require a working `/bin/sh`.
- Watchtower cannot run lifecycle hooks for a container that is not running. Stopped containers therefore cannot be protected by this hook-based mechanism.
- If the shared volume or hook labels are missing, Watchdog cannot confirm that an update is in progress and will use its normal monitoring behavior.
- Watchtower's own enable label (`com.centurylinklabs.watchtower.enable`) is separate from the Watchdog label (`watchdog.enable`).

## npm distribution

The architecture remains Bash-first. A later packaging milestone will provide a Node.js CLI launcher and publish the Bash runtime as an npm package. npm will distribute and invoke the existing implementation; it will not replace Docker communication with a second implementation. The npm package will be designed to install without silently changing system configuration or starting services.

## Development

P1 introduced project-local configuration, bootstrap and CLI. P1.1 added GitHub Actions CI. P2 extracts shared core services. P3 isolates Docker communication behind a tested integration adapter. P4 adds explicit Watchtower lifecycle coordination. P5 adds bounded monitoring and recovery. npm packaging and publication are planned as a separate release milestone after integration behavior is validated.

## License

MIT. See [LICENSE](LICENSE).
