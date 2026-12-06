# Changelog

All notable changes to Docker Watchdog are documented here.

## [0.6.0] - 2026-12-06

### Added
- Guided one-command Linux installer using `curl | sudo bash`.
- Automatic creation of `/opt/docker-watchdog` and registration of `/usr/local/bin/docker-watchdog`.
- Automatic secure first-run `.env` creation with mode `0600`.
- Installer preserves existing `.env` configuration and runtime data during reinstallation.
- Automated installer integration test for setup, command registration, permissions and configuration preservation.

### Changed
- Installation documentation now leads with the one-command installer; Git is no longer required for a standard installation.
- `VERSION` and npm package metadata are synchronized at `0.6.0`.

### Security
- Installer requires root for the default system-wide installation.
- Installer refuses to overwrite an unrelated existing command in `/usr/local/bin`.
- Installer does not start monitoring, create schedules or change Docker configuration.

## [0.5.0] - 2026-12-05

### Added
- Public npm package metadata for `@maralexofficial/docker-watchdog`.
- Node.js launcher that exposes the existing Bash runtime as the global `docker-watchdog` command.
- First-run project-root bootstrap in the user's private data directory; `.env` always resides directly in that project root.
- Isolated state, lock, log and Watchtower maintenance paths for npm installations.
- npm package manifest validation and launcher smoke tests in GitHub Actions.

### Changed
- `VERSION` and `package.json` are synchronized at `0.5.0`.
- Relative runtime paths now resolve against `WATCHDOG_DATA_DIR`, while Git checkout installations continue to use the project directory by default.
- npm package contents are explicitly allow-listed; local configuration, tests, installer and CI files are excluded from the published archive.
- Node.js 22 or newer is required for npm installations.

### Security
- npm first-run configuration is created with mode `0600`.
- npm user data directory is restricted to mode `0700`.
- A first-run monitoring check is blocked until the generated configuration has been reviewed.
- npm installation does not start services, create schedules, or modify Docker configuration.

### Configuration location
- Removed the `DOCKER_WATCHDOG_ENV` override. The Bash runtime always reads `.env` from `WATCHDOG_ROOT`; npm creates a private project root and links the packaged runtime components into it.
