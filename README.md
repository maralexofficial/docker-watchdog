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

ntfy will use a generic HTTP client in a later phase. It will not depend on a personal `ntfy-send` executable.

## Development

P1 introduces the project-local configuration, bootstrap and CLI. The previous monitoring implementation is temporarily retained under `src/legacy/` to preserve behavior while later phases extract its responsibilities.

## License

MIT. See [LICENSE](LICENSE).
