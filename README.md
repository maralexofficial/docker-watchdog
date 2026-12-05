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

Runtime state, lock and log files are stored under `var/` by default.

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

## Core behavior

- The central logger writes timestamped INFO, WARN and ERROR entries to stdout and the configured project-local log file.
- A non-blocking `flock` prevents overlapping watchdog checks. The lock is released on normal exit and process termination.
- State files are keyed by a sanitized identifier and written atomically using a temporary file followed by rename. Files are created with mode `0600`.
- Unexpected command failures are logged through a shared Bash ERR trap. Expected operational failures remain handled at their call sites.
- Existing container state filenames and the previous daily-report date file remain readable during the core transition.

## Docker integration

All Docker CLI communication is isolated in `src/integrations/docker/docker.sh`. The adapter provides daemon checks, monitored-container listing, container inspection, label lookup and restart operations. Set `WATCHDOG_DOCKER_BIN` to an alternate Docker-compatible executable for controlled environments and tests; the default is `docker`.

## Development

P1 introduced project-local configuration, bootstrap and CLI. P1.1 added GitHub Actions CI. P2 extracts shared core services. P3 isolates Docker communication behind a tested integration adapter while retaining the existing monitoring workflow. Watchtower lifecycle detection is planned for P4.

## License

MIT. See [LICENSE](LICENSE).
