| `WATCHDOG_BROKER_SOCKET` | `/run/docker-watchdog/broker.sock` | Unix socket for the restricted Docker action broker. Must be directly inside `/run/docker-watchdog`; the Watchdog process does not access the Docker socket. |
# Configuration reference

Docker Watchdog reads one configuration file: `.env` directly in the project root. It does not support a separate env-file path.

 - Production host installation (system installer or global npm CLI): `/opt/docker-watchdog/.env`
- Development checkout: `.env` in the checkout/project root

The global npm package is a CLI distribution, not a separate per-user production installation. It defaults to `/opt/docker-watchdog` and delegates to the system-owned runtime when the system installation marker exists. Do not use `~/.local/share/docker-watchdog`, `$XDG_DATA_HOME/docker-watchdog` or a custom `DOCKER_WATCHDOG_HOME` as a parallel production data root. See [the canonical path contract](PATHS.md).

## First-time setup

The installer creates `.env` from `.env.example`. For an existing checkout:

```bash
cp .env.example .env
chmod 600 .env
```

Edit the file using your preferred editor. For a system installation:

```bash
sudo nano /opt/docker-watchdog/.env
```

For the production host installation (including when invoking the global npm CLI):

```bash
sudo nano /opt/docker-watchdog/.env
sudo chmod 600 /opt/docker-watchdog/.env
```

The configuration is parsed as data by the watchdog's strict environment-file parser; it is never executed as Bash code. Use KEY=VALUE assignments and do not put spaces around the equals sign. Keep secrets private, do not commit `.env`, and preserve the restrictive file permissions created by the installer or npm bootstrap.

## Automatic npm configuration migration

Every npm launcher start checks the project-root `.env` against the packaged `.env.example`.

- Missing settings are appended with their current template defaults.
- Existing values, including credentials and custom paths, are never overwritten.
- Unknown or legacy settings are retained; obsolete keys are not deleted automatically.
- The managed `DOCKER_WATCHDOG_CONFIG_VERSION` marker tracks the configuration schema. A newer schema marker than the installed package is rejected rather than downgraded.
- Before a change, the original file is copied to `.env.backup-<timestamp>-<pid>` in the same project root.
- The replacement is written atomically. Both the migrated file and backup use permission mode `0600`.
- If no migration is needed, the file is not rewritten and no backup is created.
- Symlinked or non-regular `.env` files are rejected for safety.

The migration runs automatically before the Bash runtime starts. You do not need to recreate the `.env` after updating the global npm package. Review newly appended defaults if you have custom operational requirements.

## All supported settings

### Docker monitoring and paths

| Variable | Default | Description |
|---|---|---|
| `WATCHDOG_DATA_DIR` | Project root | Base directory for relative runtime paths. Set internally by the npm launcher; normally leave this at its default. |
| `WATCHDOG_BROKER_SOCKET` | `/run/docker-watchdog/broker.sock` | Unix socket for the restricted Docker action broker. Must be directly inside `/run/docker-watchdog`; the Watchdog process does not access the Docker socket. |
| `WATCHDOG_LABEL` | `watchdog.enable` | Docker label used to select containers for monitoring. Only containers with this label set to the literal value `true` are monitored. |
| `WATCHDOG_RESTART_LABEL` | `watchdog.restart` | Per-container opt-in label for automatic recovery. A value of `true` allows restart attempts; missing or any other value disables automatic restarts. |
| `WATCHDOG_STATE_DIR` | `./var/states` | Directory for persistent container states, recovery counters, active outage/maintenance timestamps and daily event journals. Daily journals are retained for 90 days. Relative paths are resolved from the project root. |
| `WATCHDOG_LOG_ENABLED` | `true` | Enables the technical application logger. Set to `false` to disable its console and file output. |
| `WATCHDOG_LOG_FILE` | `./log/watchdog.log` | Technical application log. The default resolves to the project root's `log/` directory for every installation type. |
| `WATCHDOG_LOG_LEVEL` | `INFO` | Minimum technical log level: `DEBUG`, `INFO`, `WARN` or `ERROR`. |
| `WATCHDOG_LOG_MAX_SIZE_MB` | `10` | Maximum size of the technical log before rotation, in MiB (1–1024). |
| `WATCHDOG_LOG_ROTATIONS` | `5` | Number of rotated technical log files to retain (1–20), in addition to the active log. |
| `MONITORING_LOG_ENABLED` | `true` | Enables the independent monitoring event log. It can operate without ntfy or SMTP. |
| `MONITORING_LOG_FILE` | `./log/monitoring.log` | Monitoring event log containing the same rendered event message body as notification integrations. The default resolves to the project root's `log/` directory for every installation type. |
| `MONITORING_LOG_MAX_SIZE_MB` | `10` | Maximum size of the monitoring event log before rotation, in MiB (1–1024). |
| `MONITORING_LOG_ROTATIONS` | `5` | Number of rotated monitoring log files to retain (1–20), in addition to the active log. |
| `WATCHDOG_LOCK_FILE` | `./var/watchdog.lock` | Lock file preventing overlapping checks. Relative paths are resolved from the project root. |
| `WATCHDOG_TIMEZONE` | `Europe/Berlin` | Time zone used for log timestamps and daily-report scheduling. Use a valid system time-zone name, such as `UTC` or `Europe/Berlin`. |

### Logging architecture

Docker Watchdog separates monitoring events from technical application diagnostics.

- The **monitoring event log** contains the same rendered event message body that is delivered to ntfy and SMTP. It is an output channel in its own right and can be the only enabled output. A container-related message includes the exact Docker container name. Its output is controlled by `MONITORING_LOG_ENABLED` and `MONITORING_LOG_FILE`.
- The **application log** records internal runtime diagnostics. Its output is controlled independently by `WATCHDOG_LOG_ENABLED`, `WATCHDOG_LOG_FILE` and `WATCHDOG_LOG_LEVEL`.

Both logs are enabled by default. ntfy and SMTP remain disabled by default. A valid untouched default `.env` does not need to be edited before monitoring can run.

```dotenv
MONITORING_LOG_ENABLED=true
MONITORING_LOG_FILE=./log/monitoring.log
WATCHDOG_LOG_ENABLED=true
WATCHDOG_LOG_FILE=./log/watchdog.log
WATCHDOG_LOG_LEVEL=INFO
WATCHDOG_LOG_MAX_SIZE_MB=10
WATCHDOG_LOG_ROTATIONS=5
MONITORING_LOG_MAX_SIZE_MB=10
MONITORING_LOG_ROTATIONS=5
```

Set either enable flag to `false` to disable that output independently. Each log rotates independently when the next line would exceed its configured size. The active file is renamed to `.1`, older files shift up to the configured rotation count, and the oldest file is removed. Defaults retain five rotated files plus the active file for each log. Log files are written with mode `0640`; the log directory is created with mode `0750` when it does not exist. A failed write (including a full filesystem) is reported to standard error and returns a failure without recursively invoking the logger. The technical log levels are inclusive: `WARN` includes warnings and errors; `ERROR` records errors only.

### Automatic recovery

These settings apply only to containers that have both the monitoring label and the restart opt-in label.

| Variable | Default | Description |
|---|---:|---|
| `WATCHDOG_RESTART_MAX_ATTEMPTS` | `3` | Maximum number of consecutive automatic restart attempts recorded for a container. Must be a positive integer. |
| `WATCHDOG_RESTART_COOLDOWN` | `300` | Minimum number of seconds between restart attempts for the same container. Must be a positive integer. |

The counter and last-attempt timestamp are stored persistently. When the maximum is reached, automatic recovery is paused for that container. The counter resets after the container is observed running again. These limits are per container, not global.

### Watchtower coordination

| Variable | Default | Description |
|---|---|---|
| `WATCHDOG_MAINTENANCE_DIR` | `./var/maintenance` | Directory where Watchtower lifecycle hooks create and remove maintenance marker files. Relative paths are resolved from the project root. |
| `WATCHDOG_MAINTENANCE_TIMEOUT` | `900` | Maximum marker age in seconds. Older markers are considered stale and removed. Must be a positive integer. |

The watchdog and monitored containers must access the same shared writable volume. See [Watchtower integration](FEATURES.md#watchtower-update-coordination) for the Compose example and lifecycle-hook labels.

### ntfy notifications

| Variable | Default | Description |
|---|---|---|
| `NTFY_ENABLED` | `false` | Enables ntfy notifications when set to the literal value `true`. When disabled, no ntfy request is made. |
| `NTFY_SERVER` | `https://ntfy.sh` | ntfy server origin. Must be HTTP or HTTPS and must not contain a path. |
| `NTFY_TOPIC` | `docker-monitoring` | Topic name. Allowed characters: letters, numbers, underscores and hyphens. |
| `NTFY_TOKEN` | empty | Optional ntfy access token. Sent as a Bearer authorization header. |
| `NTFY_USERNAME` | empty | Optional Basic Auth username. Must be used together with `NTFY_PASSWORD`. |
| `NTFY_PASSWORD` | empty | Optional Basic Auth password. Must be used together with `NTFY_USERNAME`. |
| `NTFY_PRIORITY` | `4` | Default priority for event notifications. Valid values are 1 (minimum) through 5 (maximum). |
| `NTFY_TAGS` | `warning` | Default comma-separated ntfy tags or emoji short names for event notifications. |
| `NTFY_TIMEOUT` | `10` | Maximum HTTP request duration in seconds. Must be a positive integer. |
| `WATCHDOG_DAILY_REPORT_TIME` | `20:00` | Local time, in 24-hour `HH:MM` format, after which the historical daily report becomes due. The report aggregates persisted events and durations from the report day. |

Configure exactly one authentication method: either `NTFY_TOKEN`, or both `NTFY_USERNAME` and `NTFY_PASSWORD`. Do not combine token and Basic Auth. The server URL must be an origin such as `https://ntfy.example.net`; reverse-proxy subpaths are not supported by this setting.

Example using a private ntfy server and token:

```dotenv
NTFY_ENABLED=true
NTFY_SERVER=https://ntfy.example.net
NTFY_TOPIC=docker-monitoring
NTFY_TOKEN=tk_replace_with_your_token
NTFY_PRIORITY=4
NTFY_TAGS=warning
NTFY_TIMEOUT=10
WATCHDOG_DAILY_REPORT_TIME=20:00
WATCHDOG_TIMEZONE=Europe/Berlin
```

Example using Basic Auth instead:

```dotenv
NTFY_ENABLED=true
NTFY_SERVER=https://ntfy.example.net
NTFY_TOPIC=docker-monitoring
NTFY_TOKEN=
NTFY_USERNAME=watchdog
NTFY_PASSWORD=replace-with-your-password
```

Do not paste real tokens or passwords into issue reports, screenshots, shell history, or public repositories.

### SMTP email notifications

SMTP is an independent delivery channel. It can be enabled alone or alongside ntfy.

| Variable | Default | Description |
|---|---|---|
| `SMTP_ENABLED` | `false` | Enables SMTP email notifications when set to the literal value `true`. |
| `SMTP_HOST` | empty | SMTP server hostname or IPv4 address, without protocol or port. Required when SMTP is enabled. |
| `SMTP_PORT` | `587` | SMTP server port. Common values are 587 for STARTTLS and 465 for implicit TLS. |
| `SMTP_SECURITY` | `starttls` | Transport security: `starttls`, `ssl` (implicit TLS) or `none`. Use `none` only on a trusted network. |
| `SMTP_USERNAME` | empty | Optional SMTP authentication username. |
| `SMTP_PASSWORD` | empty | SMTP password; must be configured together with the username. |
| `SMTP_FROM` | empty | Sender email address. Required when SMTP is enabled. |
| `SMTP_TO` | empty | One or more recipient email addresses, separated by commas. Required when SMTP is enabled. |
| `SMTP_TIMEOUT` | `15` | Maximum SMTP connection and delivery duration in seconds. |

The default configuration uses STARTTLS on port 587. For implicit TLS, use `SMTP_SECURITY=ssl` and normally port 465. The `none` mode sends without transport encryption and should be restricted to trusted private networks. Configure both username and password, or leave both empty if the server allows unauthenticated relay from the host.

Example using authenticated submission:

```dotenv
SMTP_ENABLED=true
SMTP_HOST=mail.example.net
SMTP_PORT=587
SMTP_SECURITY=starttls
SMTP_USERNAME=watchdog@example.net
SMTP_PASSWORD=replace-with-your-mailbox-password
SMTP_FROM=watchdog@example.net
SMTP_TO=admin@example.net
SMTP_TIMEOUT=15
```

Multiple recipients may be entered as a comma-separated list. Docker Watchdog uses curl's SMTP support; no separate mail transfer agent or mail client is required. Keep credentials private and do not commit them.

## Notification test

For ntfy, create a topic on your server and make sure the receiving device or app is subscribed to exactly that topic.
Create an access token with publish permission for the topic (recommended), or configure Basic Auth.
Set `NTFY_ENABLED=true`, the server origin, topic and authentication in the project-root `.env`.
For SMTP, set `SMTP_ENABLED=true` and configure the host, port, TLS mode, sender, recipient and optional authentication. Docker Watchdog requires `curl` when either notification channel is enabled.
```bash
sudo docker-watchdog status
sudo docker-watchdog check
sudo tail -n 100 /opt/docker-watchdog/log/monitoring.log
sudo tail -n 100 /opt/docker-watchdog/log/watchdog.log
```

The monitoring log is enabled by default and does not require ntfy or SMTP. To test it directly, run `docker-watchdog notify-test log`; to test every enabled output, run `docker-watchdog notify-test`. The command writes the shared test-message template to `MONITORING_LOG_FILE`.

For the production system installation, run the command with the normal administrative/runtime permissions. The global npm CLI delegates to the same project root; it does not create a separate per-user data directory. Test all enabled outputs, or select one:

```bash
sudo docker-watchdog notify-test
sudo docker-watchdog notify-test ntfy
sudo docker-watchdog notify-test smtp
sudo docker-watchdog notify-test log
sudo docker-watchdog notify-test all
```

For a development checkout, run as the account that owns the checkout. With no argument, the command tests every enabled output. Use `log`, `ntfy` or `smtp` to test one output, or `all` to test every enabled output. A requested disabled channel is an error. The command does not require a Docker monitoring check and returns a non-zero exit status if any delivery fails.

Prefer `docker-watchdog notify-test ntfy` for a delivery test. This uses the configured transport and avoids placing the ntfy token in a curl command-line argument.
## Path handling

Relative paths for state, lock, maintenance and log files are resolved against the project root, not the current working directory. Both logs default to the project's `log/` directory for system, npm and development installations. Legacy defaults under `var/` and the briefly used `/var/log/docker-watchdog/` defaults are normalized to `log/` at runtime. Explicit custom paths remain supported. The log directory is created automatically on first write; the executing account must be able to write to the project root.

## Configuration validation

The watchdog rejects invalid values before running a command. Among other checks:

- `WATCHDOG_LOG_ENABLED`, `MONITORING_LOG_ENABLED`, `NTFY_ENABLED` and `SMTP_ENABLED` must be `true` or `false`.
- `NTFY_PRIORITY` must be from `1` to `5`.
- `NTFY_TIMEOUT`, restart limits, cooldown and maintenance timeout must be positive integers.
- `NTFY_SERVER` must be an HTTP(S) origin without a path.
- `NTFY_TOPIC` may contain only letters, numbers, underscores and hyphens.
- Token authentication and Basic Auth cannot be enabled together.
- Basic Auth username and password must either both be set or both be empty.
- `SMTP_PORT` must be between 1 and 65535; `SMTP_TIMEOUT` must be a positive integer.
- `SMTP_SECURITY` must be `starttls`, `ssl` or `none`.
- SMTP username and password must either both be set or both be empty.
- When SMTP is enabled, host, sender and at least one valid recipient are required.
- `WATCHDOG_DAILY_REPORT_TIME` must use 24-hour `HH:MM` notation.

## Related documentation

- [Features and operating guide](FEATURES.md)
- [Installation and removal](../README.md#installation)
