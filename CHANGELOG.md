# Changelog

All notable changes to Docker Watchdog are documented here.

## [1.2.1] - 2026-12-09

### Fixed
- Add `update.sh` as the supported update path for an existing system installation. It refuses when no installation exists, reports installed -> new version, exits cleanly when already up to date, refuses downgrades unless `--allow-downgrade` is given, backs up `.env`, `VERSION` and the previous program files under `backup/<timestamp>/`, preserves `.env` and the scheduler, restarts the restricted broker explicitly and verifies the update with a real `docker-watchdog check`.
- Restart the restricted broker explicitly in `bootstrap/broker.sh` (`systemctl restart` after `enable`) instead of only `systemctl enable --now`. `enable --now` does not restart an already-running broker, so a re-install or update left the old broker code running in memory – the live 1.2.1 update only took effect after a manual broker restart.
- Refuse re-running `install.sh` over an existing installation and point at `update.sh` instead (explicit `DOCKER_WATCHDOG_ALLOW_REINSTALL=true` still allows a full reinstall; npm upgrades are exempt because the package manager is the update mechanism there).
- Pin the mocked broker directory to `0755` in `tests/docker-setup.sh`, so the Docker setup test is independent of the ambient umask. The exact `root:0755` check in `bootstrap/broker.sh` is unchanged.
- Authorize root (UID 0) in the Docker action broker in addition to the configured watchdog client UID. Manual CLI checks run as root (`sudo docker-watchdog check`) were rejected with a misleading "Docker daemon is unavailable" even though Docker was running. Root already has direct access to the Docker Engine socket, so this grants no new privilege; it only uses the same restricted broker protocol. Any other UID is still rejected.
- Report the concrete broker/Docker reason instead of the generic "Docker daemon is unavailable." when a check cannot reach Docker. A rejected broker user now reports that only the watchdog user and root may use the broker, a real Docker socket/API failure still reports the daemon as unavailable with its detail, and other broker failures report the broker as unavailable with its detail.

## [1.2.0] - 2026-12-08

### Added
- Add a Docker setup assistant that prepares the dedicated host identity, restricted broker, configuration, Compose deployment and application container.
- Add a unified Docker deployment uninstaller with ownership-marker checks and explicit confirmation.
- Define three complete installation methods: system installer, npm global installation and Docker container setup.

### Changed
- Centralize restricted broker installation in `bootstrap/broker.sh` and remove the standalone broker installer/uninstaller scripts.
- Make the npm global installation run the canonical system installer through its privileged postinstall hook.
- Align README, container deployment and canonical path documentation with the three supported installation methods.
- Set Docker Compose and setup defaults to image version `1.2.0`.
- Synchronize package metadata and VERSION at `1.2.0`.

### Security
- Keep Docker Engine socket access exclusively in the restricted host broker; the application container receives only the broker socket.
- Remove obsolete standalone broker installer references from CI, release checks and security regression tests.
- Remove only Docker resources that are demonstrably owned by the Docker Watchdog installation.

### Release status
- Released on 2026-12-08 as npm package `1.2.0`, Docker Hub image `1.2.0`/`latest` and GitHub release `v1.2.0`.

## [1.1.0] - 2026-12-07

### Changed
- Standardize the canonical host installation root at `/opt/docker-watchdog` for configuration, runtime state and logs.
- Make the global npm CLI use the shared host root and delegate to the system-owned runtime when the system installation marker is present.
- Protect system-owned installations from removal by the standalone npm uninstaller.
- Align installation, path, architecture and feature documentation with the shared host layout and scheduler ownership.

### Compatibility
- The existing `1.0.0` release remains unchanged. This release packages the post-`1.0.0` path and npm launcher changes from `main`.

## [1.0.0] - 2026-12-07

### Release
- Establish the 1.0.0 version baseline for the Docker image and npm package.
- Align the container Compose defaults and deployment example with image tag `1.0.0`.
- This version entry prepares the release; it does not indicate that the image has been published to Docker Hub or the npm package has been released.

## [0.14.0] - 2026-12-06

### Security
- Parse the project-root .env as configuration data instead of executing it as Bash code.
- Keep ntfy bearer tokens and SMTP credentials out of curl process arguments.
- Harden SMTP temporary-file handling and cleanup.
- Add ownership and path validation to system and npm uninstall operations.
- Reject unsafe Watchtower maintenance markers and writable maintenance paths.

### Added
- Modular monitoring, recovery workflow and daily-report orchestration.
- Watchtower pre-/post-update lifecycle hooks with per-container maintenance markers, stale-marker expiry and transition suppression.
- Independent monitoring event and technical application logs with configurable size limits and rotation retention.
- Historical daily event journals and per-container report summaries, including downtime and maintenance duration accounting.
- docker-watchdog report-test for placeholder daily-report delivery testing.
- SMTP, Docker lifecycle, security regression and release-policy test coverage.
- Tag-driven GitHub release workflow with npm Trusted Publishing, provenance, source/npm archives and SHA-256 checksums.

### Changed
- Centralize monitoring event templates so the monitoring log, ntfy and SMTP receive the same rendered event body.
- Include Docker container names in container-specific event messages.
- Pin GitHub Actions dependencies to immutable commit SHAs.
- Support installer source selection by branch, tag or commit; document full-SHA installation for reproducible deployments.
- Overhaul README and align configuration, feature and release documentation with implemented behavior.

### Compatibility
- No configuration migration is required. Existing project-root .env values are preserved; the npm launcher appends missing settings from the packaged template.

## [0.13.1] - 2026-12-06

### Added
- CLI command `docker-watchdog report-test` to send a complete daily-report-shaped test message with clearly marked placeholder data.
- Optional output selection for `log`, `ntfy`, `smtp` or `all`, matching the `notify-test` command behavior.
- Automated tests for report-test delivery routing, disabled channels, transport failures and non-modification of persistent report history.

### Changed
- CLI help, README and feature documentation now include the daily report delivery test.

## [0.13.0] - 2026-12-06

### Added
- Persistent daily event journals for container outages, recoveries, restart attempts, failed restarts, recovery limits and Watchtower maintenance sessions.
- Historical daily reports with per-container event breakdowns, downtime and maintenance durations, including ongoing intervals and cross-midnight duration accounting.
- Automatic cleanup of daily event journals older than 90 days after successful report delivery.
- Automated report tests for event aggregation, per-container summaries and cross-day downtime calculations.

### Changed
- Daily reports now summarize the complete recorded day instead of only the final monitoring check snapshot.
- Event history is collected independently of whether a daily report is currently due.

## [0.12.1] - 2026-12-06

### Changed
- Keep both monitoring and technical application logs in the dedicated `log/` directory inside the Docker Watchdog project root for every installation type.
- Normalize legacy built-in log paths from `var/` and `/var/log/docker-watchdog/` to the project-local `log/` directory while preserving explicit custom paths.
- Create the log directory automatically with restrictive permissions on first write.

## [0.12.0] - 2026-12-06

### Superseded
- The temporary `/var/log/docker-watchdog/` default is replaced by the project-local `log/` directory in v0.12.1.

## [0.11.0] - 2026-12-06

### Added
- Automatic npm `.env` schema migration on every launcher startup.
- Missing settings are appended from the current `.env.example` without overwriting existing values or removing unknown legacy settings.
- A permission-restricted backup is created before each configuration change; migrated files retain mode `0600`.
- Atomic configuration replacement and refusal to migrate symlinked or non-regular `.env` files.
- A configuration schema marker to track migration compatibility.

## [0.10.1] - 2026-12-06

### Fixed
- Include the monitoring event log as a first-class output in `notify-test`.
- Test all enabled outputs by default, including monitoring-log-only installations.
- Support `docker-watchdog notify-test log` and report disabled or failed log output clearly.
- Show monitoring-log status alongside ntfy and SMTP in the CLI.

## [0.10.0] - 2026-12-06

### Added
- Independent monitoring event log and technical application log.
- Centralized event templates shared by monitoring log, ntfy and SMTP.
- Docker container names in container-specific notification messages.
- Daily reports with monitored container names.

### Changed
- The default .env template is valid without manual edits.
- ntfy and SMTP remain optional; both log outputs can be disabled independently.

## [0.9.2] - 2026-12-06

### Documentation
- Add complete scheduling instructions for npm installations using systemd timers or cron.
- Document scheduler activation, status checks, disabling, custom npm data roots, updates and safe uninstallation.

## [0.9.1] - 2026-12-06

### Fixed
- Route warning and error log messages to stderr while keeping informational output on stdout.
- Avoid duplicate error output when a command has already emitted a specific diagnostic.
- Report unexpected command failures without exposing raw shell commands or potentially sensitive arguments.
- Handle startup component-loading failures and Ctrl+C/SIGTERM with clear console messages and conventional exit codes.
- Ensure notification CLI errors use the central error handler.
- Fix ShellCheck SC2034 warnings by asserting captured ntfy and SMTP transport arguments in tests.

## [0.9.0] - 2026-12-06

### Added
- SMTP email notification transport using curl with STARTTLS, implicit TLS and optional plain SMTP modes.
- Independent `SMTP_ENABLED` configuration; ntfy and SMTP can be enabled simultaneously.
- SMTP authentication, configurable sender, multiple comma-separated recipients and delivery timeout.
- Generic `docker-watchdog notify-test` command with optional `ntfy`, `smtp` or `all` selector.
- Automated tests for notification fan-out, channel selection, disabled channels, transport failures, SMTP authentication, recipients and TLS modes.

### Changed
- Normal alerts, recovery notifications and daily reports are delivered through every enabled notification channel.
- Removed the ntfy-specific `ntfy-test` alias; the generic command is now the sole notification test interface.
- README, configuration reference and feature guide document SMTP and generic notification testing.
- `VERSION` and npm package metadata are synchronized at `0.9.0`.

## [0.8.0] - 2026-12-06

### Added
- CLI command `docker-watchdog notify-test` and alias `docker-watchdog ntfy-test` to send a real test notification through the configured ntfy server, topic, authentication, priority and tags.
- Automated tests for notification command routing, disabled-notification handling, transport failures and Basic Auth.

### Changed
- README now follows the standard project structure and table of contents.
- Configuration and feature guides document the notification test command and its usage.
- `VERSION` and npm package metadata are synchronized at `0.8.0`.

## [0.7.1] - 2026-12-06

### Added
- Dedicated npm uninstaller command: `docker-watchdog-uninstall`.
- Mandatory typed `REMOVE` confirmation before npm package and user-data removal.
- npm uninstaller removes the global scoped package and the npm project root, including `.env`, logs and runtime state.
- Integration tests cover cancellation and confirmed npm cleanup.

### Changed
- README documents complete removal for both the system installer and npm installation.
- `VERSION` and npm package metadata were synchronized at `0.7.1`.

### Security
- npm uninstallation requires an interactive terminal and the exact confirmation phrase.
- If npm cannot remove the global package, project data is retained.
- The npm uninstaller must run as the same user who installed the global package.

## [0.7.0] - 2026-12-06

### Added
- Interactive scheduler selection during system installation: systemd timer, cron or manual-only mode.
- Recommended systemd `Type=oneshot` service with a persistent one-minute timer.
- Cron fallback through `/etc/cron.d/docker-watchdog`.
- Dedicated `docker-watchdog-uninstall` command.
- Mandatory typed `REMOVE` confirmation before destructive uninstallation.
- Complete system uninstallation of scheduler units/cron entry, command links, project files, credentials and runtime data.
- Integration tests for scheduler installation, reinstall preservation, confirmation handling and complete cleanup.

### Changed
- The primary installer configures automatic monitoring by default when systemd or cron is available.
- `VERSION` and npm package metadata were synchronized at `0.7.0`.

### Security
- Uninstallation explicitly warns that local `.env` credentials and runtime data will be permanently deleted.
- A mismatched or missing confirmation leaves the installation untouched.
- Docker containers, images, volumes and Docker daemon configuration are never removed or modified by the uninstaller.

## [0.6.0] - 2026-12-06

### Added
- Guided one-command Linux installer using `curl | sudo bash`.
- Automatic creation of `/opt/docker-watchdog` and registration of `/usr/local/bin/docker-watchdog`.
- Automatic secure first-run `.env` creation with mode `0600`.
- Installer preserves existing `.env` configuration and runtime data during reinstallation.
- Automated installer integration test for setup, command registration, permissions and configuration preservation.

### Changed
- Installation documentation leads with the one-command installer; Git is no longer required for a standard installation.
- `VERSION` and npm package metadata were synchronized at `0.6.0`.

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
- `VERSION` and npm package metadata were synchronized at `0.5.0`.
- Relative runtime paths resolve against `WATCHDOG_DATA_DIR`, while Git checkout installations continue to use the project directory by default.
- npm package contents are explicitly allow-listed; local configuration, tests, installer and CI files are excluded from the published archive.
- Node.js 22 or newer is required for npm installations.

### Security
- npm first-run configuration is created with mode `0600`.
- npm user data directory is restricted to mode `0700`.
- A first-run monitoring check is blocked until the generated configuration has been reviewed.
- npm installation does not start services, create schedules, or modify Docker configuration.

### Configuration location
- The `DOCKER_WATCHDOG_ENV` override is not supported. The Bash runtime always reads `.env` from `WATCHDOG_ROOT`; npm creates a private project root and links the packaged runtime components into it.
