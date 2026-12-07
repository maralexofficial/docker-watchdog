# Features and operating guide

This guide describes the behavior of Docker Watchdog as implemented in the current release.

## How monitoring works

Docker Watchdog queries the Docker daemon through the Docker CLI. It selects containers with the configured monitoring label (default: `watchdog.enable=true`) and inspects their runtime and health state.

| Observed state | Meaning | Watchdog behavior |
|---|---|---|
| Running / healthy | Container is running and not unhealthy | Records the running state. If it was previously down, sends a recovery notification. |
| Down | Container is stopped or Docker health status is `unhealthy` | Sends an alert on the transition into down state. Automatic restart is considered only when the restart label is enabled. |
| Starting | Docker health check is still starting | Skips recovery for this check and counts the container as unknown/starting. |
| Unknown | Docker inspection failed or state could not be determined | Skips recovery for this check. |
| Watchtower maintenance | A valid pre-update marker exists | Suppresses the normal down alert and automatic restart while the update is in progress. |

Containers without the monitoring label are ignored. Monitoring and automatic recovery are separate: a container can be monitored and alert without being restarted.

## Docker labels

Add labels to each service that should be monitored:

```yaml
services:
  app:
    image: your-image:latest
    labels:
      watchdog.enable: "true"
      watchdog.restart: "true"
```

- `watchdog.enable=true`: include this container in monitoring.
- `watchdog.restart=true`: allow automatic restart attempts if the container is down.
- Omit `watchdog.restart` or set it to `false` to monitor and notify without automatic restart.

The label names can be changed globally using `WATCHDOG_LABEL` and `WATCHDOG_RESTART_LABEL` in `.env`.

## Automatic recovery

Recovery is opt-in per container and bounded by two settings:

- `WATCHDOG_RESTART_MAX_ATTEMPTS` (default `3`): maximum consecutive restart attempts.
- `WATCHDOG_RESTART_COOLDOWN` (default `300` seconds): minimum wait between attempts for the same container.

The attempt counter and last-attempt timestamp are persisted. A restart is not attempted during the cooldown. Once the configured maximum has been reached, further automatic attempts are paused. The watchdog resets recovery state after it observes the container running again.

A successful Docker restart command is not by itself considered recovery: the watchdog checks the container state again after a short wait. It sends a recovery notification only when the container is observed running. Recovery policy is independent for every container.

## Notifications

Docker Watchdog has three independent event outputs: the local monitoring event log, ntfy over HTTP and SMTP email. The monitoring log is enabled by default and works without network services; ntfy and SMTP are optional and can be enabled independently or together. Both network transports use `curl`; no separate notification daemon is required.

For ntfy, set `NTFY_ENABLED=true` and configure `NTFY_SERVER`, `NTFY_TOPIC` and one authentication method. For SMTP, set `SMTP_ENABLED=true` and configure the server, sender, recipient and optional authentication. All settings live in the project-root `.env`. See the [complete configuration reference](CONFIGURATION.md) for every option.

### Notification events

| Event | When it is sent | ntfy priority / tags |
|---|---|---|
| Container down | When a monitored container transitions into the down state | `NTFY_PRIORITY` / `NTFY_TAGS` |
| Container recovered | When a previously down container is observed running again, including after a successful automatic restart | `3` / `white_check_mark` |
| Daily status report | Once per local day, on the first successful check at or after `WATCHDOG_DAILY_REPORT_TIME` | `3` / `white_check_mark,calendar` |

A down alert is transition-based; repeated checks while the container remains down do not send another down alert. A recovery message is sent when the container returns to running state.

### Daily report

The daily report is a historical operational summary, not a notification that a check ran. It is emitted by the first successful watchdog check at or after `WATCHDOG_DAILY_REPORT_TIME`, using `WATCHDOG_TIMEZONE`, once per local date. Event history is collected during every monitoring cycle even when the daily report is not yet due.

The report contains:

- Host, report date, monitored container names and the current status snapshot (running, down, unknown/starting and Watchtower maintenance)
- Daily totals for container down transitions, recoveries, automatic restart attempts, failed restart attempts and recovery limits reached
- Per-container event breakdown for outages, recoveries, restart attempts, failed restarts, recovery limits and Watchtower maintenance sessions
- Recorded downtime for outages recovered during the report day
- Ongoing downtime at report time, including the portion of an outage that overlaps the report day when it began before midnight
- Recorded and ongoing Watchtower maintenance duration

Event history is persisted as daily TSV journals below `WATCHDOG_STATE_DIR/reports/`; active outage and maintenance start timestamps are stored alongside the watchdog state. Journal files older than 90 days are cleaned up after a report is successfully delivered. The state directory is private and should not be manually edited.

Durations are based on the time the watchdog observes state transitions, not Docker's internal event stream. Because monitoring runs on a schedule, the recorded start/end times are accurate to the interval between checks (plus any recovery operation time). A container that was already down before historical tracking was introduced may have no recorded start timestamp; its first recovery is counted, but its complete outage duration cannot be reconstructed retroactively.

The report is sent through every enabled event output: monitoring log, ntfy and/or SMTP. If delivery fails, the date is not marked as sent and a later check retries. Scheduling is owned by the deployment: the system installer configures systemd or cron for the canonical host installation (including the global npm CLI when paired with the system installer). A standalone npm-only installation does not install a scheduler and must be run by an external scheduler or manually.
### SMTP email

SMTP supports STARTTLS (`SMTP_SECURITY=starttls`, normally port 587), implicit TLS (`SMTP_SECURITY=ssl`, normally port 465) or no transport encryption (`SMTP_SECURITY=none`, only on trusted networks). Configure `SMTP_HOST`, `SMTP_FROM`, `SMTP_TO`, and optionally `SMTP_USERNAME`/`SMTP_PASSWORD`. Multiple recipients can be comma-separated. See [SMTP configuration](CONFIGURATION.md#smtp-email-notifications).

### Test delivery

After saving the project-root `.env`, run:

```bash
sudo docker-watchdog notify-test
sudo docker-watchdog notify-test ntfy
sudo docker-watchdog notify-test smtp
sudo docker-watchdog notify-test log
sudo docker-watchdog notify-test all
sudo docker-watchdog report-test
sudo docker-watchdog report-test ntfy
sudo docker-watchdog report-test smtp
sudo docker-watchdog report-test log
```

For npm installations, omit `sudo`. `notify-test` tests the generic notification template; `report-test` sends a full daily-report-shaped message populated with clearly marked placeholder data. Both commands test every enabled output by default. Select `log`, `ntfy` or `smtp` to test one output; `all` tests every enabled output. A requested disabled output is an error. Success is reported separately for each output, and either command returns a non-zero status if any delivery fails. Neither command runs a Docker monitoring check. `report-test` does not read or modify the persisted daily event history and does not mark the real daily report as sent.

### Troubleshooting notifications

- Confirm that at least one event output is enabled: `MONITORING_LOG_ENABLED=true`, `NTFY_ENABLED=true` or `SMTP_ENABLED=true`.
- For ntfy, confirm `NTFY_ENABLED=true`.
- Verify that `NTFY_SERVER` is an HTTP(S) origin without a path and that the topic is correct.
- Confirm the client is subscribed to the same server and topic.
- Use either a Bearer token or complete Basic Auth credentials, not both.
- Ensure `curl` is installed and the host can reach the ntfy server.
- For SMTP, verify `SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURITY`, sender/recipient addresses and credentials. Confirm that outbound SMTP is allowed by the host firewall and mail provider.
- Check the watchdog log for ntfy HTTP errors or SMTP connection/authentication failures. Delivery errors are returned by curl.
- A notification may not be sent for every check: down alerts are transition-based, and the daily report is sent at most once per local date.

## Watchtower update coordination

Docker Watchdog coordinates with Watchtower through per-container lifecycle hooks. The pre-update hook creates a maintenance marker before Watchtower stops a container; the post-update hook removes it after the replacement starts. While the marker is active, Docker Watchdog suppresses down alerts and automatic recovery for that container.

This is an explicit opt-in integration. Enable lifecycle hooks on the Watchtower service with `WATCHTOWER_LIFECYCLE_HOOKS=true`. If Watchtower uses label filtering (`WATCHTOWER_LABEL_ENABLE=true`), each eligible service must also carry `com.centurylinklabs.watchtower.enable=true`.

### Docker Compose example

The example below assumes a system installation at `/opt/docker-watchdog` and the default host maintenance directory `/opt/docker-watchdog/var/maintenance`. Adjust both host paths to match the actual Docker Watchdog installation and `WATCHDOG_MAINTENANCE_DIR` setting.

```yaml
services:
  app:
    image: your-app-image
    container_name: app
    labels:
      watchdog.enable: "true"
      watchdog.restart: "true"
      com.centurylinklabs.watchtower.enable: "true"
      com.centurylinklabs.watchtower.lifecycle.pre-update: "/bin/sh /usr/local/bin/docker-watchdog-watchtower-hook pre-update app"
      com.centurylinklabs.watchtower.lifecycle.post-update: "/bin/sh /usr/local/bin/docker-watchdog-watchtower-hook post-update app"
    volumes:
      - /opt/docker-watchdog/var/maintenance:/run/docker-watchdog/maintenance
      - /opt/docker-watchdog/src/integrations/watchtower/hook.sh:/usr/local/bin/docker-watchdog-watchtower-hook:ro

  watchtower:
    image: containrrr/watchtower
    environment:
      WATCHTOWER_LIFECYCLE_HOOKS: "true"
      WATCHTOWER_LABEL_ENABLE: "true"
```

The `container_name` must match the name passed to both hook commands exactly. Repeat the two lifecycle labels and both volume mounts for every monitored service that Watchtower may update. The maintenance directory is mounted read-write; the hook script is mounted read-only. The target image must provide `/bin/sh`. Watchtower executes the hook inside the target container, not inside the Watchtower container.

### Lifecycle and failure handling

1. Watchtower runs the pre-update hook inside the running container immediately before stopping it. The hook atomically writes a marker containing the exact container name.
2. While the marker exists and is within `WATCHDOG_MAINTENANCE_TIMEOUT`, Docker Watchdog skips normal state evaluation, down alerts and automatic recovery for that container.
3. Watchtower runs the post-update hook after the replacement container starts. The hook removes only that container's marker.
4. If the post-update hook cannot run (for example, the replacement fails to start), the marker expires after `WATCHDOG_MAINTENANCE_TIMEOUT` seconds (default: 900). The next watchdog check removes the stale marker and resumes normal monitoring.

Docker container names are validated and used verbatim as marker filenames. This avoids collisions caused by replacing unsupported characters with underscores. Invalid names and symlinked maintenance paths or marker files fail closed: recovery is suppressed rather than risking a false restart.

### Requirements and limitations

- Watchtower lifecycle hooks must be enabled with `WATCHTOWER_LIFECYCLE_HOOKS=true`.
- The monitored container must provide `/bin/sh` and have the hook script mounted at the path used by its labels.
- The hook process must be able to write to the shared maintenance directory; the watchdog must be able to read and remove markers.
- Stopped containers cannot execute lifecycle hooks. This integration therefore cannot protect updates for containers that are already stopped.
- If the shared directory or hook labels are missing or misconfigured, Watchtower cannot create or clear markers and normal monitoring applies.
- The maintenance directory is a shared writable trust boundary. Mount it only into containers whose lifecycle hooks you trust. A container with write access can create or remove markers; validation and expiry limit accidental or stale markers but do not authenticate a malicious writer.
- The Watchtower enable label (`com.centurylinklabs.watchtower.enable`) is separate from the Docker Watchdog monitoring label (`watchdog.enable`).

## CLI reference

The CLI command is `docker-watchdog` for both installation methods.

| Command | Description |
|---|---|
| `docker-watchdog help` | Show available commands and usage. |
| `docker-watchdog status` | Show the project root and whether the root `.env` file exists. |
| `docker-watchdog version` | Print the installed version. |
| `docker-watchdog check` | Run one monitoring and recovery check. |
| `docker-watchdog notify-test` | Test all enabled event outputs. |
| `docker-watchdog notify-test ntfy` | Test ntfy only. |
| `docker-watchdog notify-test smtp` | Test SMTP only. |
| `docker-watchdog notify-test log` | Write the shared test message to the monitoring event log only. |
| `docker-watchdog notify-test all` | Test every enabled output. |
| `docker-watchdog report-test` | Send a placeholder daily report to all enabled outputs. |
| `docker-watchdog report-test ntfy` | Send the placeholder report through ntfy only. |
| `docker-watchdog report-test smtp` | Send the placeholder report through SMTP only. |
| `docker-watchdog report-test log` | Write the placeholder report to the monitoring event log only. |
| `docker-watchdog report-test all` | Send the placeholder report through every enabled output. |

System installation commands generally require root because the system scheduler runs the watchdog as root and needs Docker daemon access:

```bash
sudo docker-watchdog status
sudo docker-watchdog check
```

For npm installations, run as the same user who installed the package, without `sudo`:

```bash
docker-watchdog status
docker-watchdog check
```

`notify-test` writes a test event to the monitoring log and sends real test messages through enabled network channels, or a selected output when requested. It does not require Docker monitoring to run. The CLI does not provide scheduler-management or configuration-editing subcommands.

## Scheduling

The system installer offers one of three modes:

- **systemd timer:** recommended on systemd systems. A oneshot service is triggered every minute. Inspect it with `sudo systemctl status docker-watchdog.timer` and view execution logs with `sudo journalctl -u docker-watchdog.service`.
- **Cron:** installs `/etc/cron.d/docker-watchdog` and runs a check every minute.
- **Manual:** no recurring check is configured.

Only one scheduler is configured by the system installer. Re-running it lets you switch between systemd, cron and manual mode. The global npm package does not configure systemd or cron itself; when used with the system installation it delegates to the shared system runtime and uses the scheduler configured by that installer. A standalone npm-only installation requires an external scheduler for recurring checks.

### Scheduling an npm installation

The following examples assume that the global npm package was installed by `root`, so the default npm project root is `/root/.local/share/docker-watchdog` and the scheduler runs as `root`. This is common on Docker hosts because the watchdog needs permission to inspect and restart containers. If npm was installed by another user, run the scheduler as that same user, use that user's home directory, and ensure the account has the required Docker permissions. Each user has a separate npm project root and `.env`; do not run a root installation from a non-root scheduler or vice versa.

First, run these commands as the npm installation user:

```bash
command -v docker-watchdog
docker-watchdog status
```

Use the absolute path printed by `command -v` in the scheduler configuration. The first launch prepares the project root and creates `.env`. Review the configuration and run one manual check before enabling automation:

```bash
nano /root/.local/share/docker-watchdog/.env
chmod 600 /root/.local/share/docker-watchdog/.env
docker-watchdog check
```

#### systemd timer (recommended)

Create `/etc/systemd/system/docker-watchdog.service`:

```ini
[Unit]
Description=Docker Watchdog (npm installation)
Requires=docker.service
After=docker.service

[Service]
Type=oneshot
User=root
Environment=HOME=/root
ExecStart=/usr/local/bin/docker-watchdog check
```

Use the canonical CLI `/usr/local/bin/docker-watchdog` and project root `/opt/docker-watchdog`. Production scheduling is managed by the system installer; do not create a second service or redirect it to a per-user XDG/npm directory. For isolated development only, use a separate test checkout and scheduler.

Create `/etc/systemd/system/docker-watchdog.timer`:

```ini
[Unit]
Description=Run Docker Watchdog every minute

[Timer]
OnBootSec=1min
OnUnitActiveSec=1min
Persistent=true
Unit=docker-watchdog.service

[Install]
WantedBy=timers.target
```

Enable and inspect the timer:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now docker-watchdog.timer
sudo systemctl status docker-watchdog.timer
sudo systemctl list-timers docker-watchdog.timer
sudo journalctl -u docker-watchdog.service -f
```

The timer starts one minute after boot and triggers a oneshot check every minute. The watchdog process lock prevents overlapping checks. To stop scheduling:

```bash
sudo systemctl disable --now docker-watchdog.timer
```

#### cron

Use cron instead of systemd, not alongside it. Create `/etc/cron.d/docker-watchdog`, replacing the executable path with the absolute path returned by `command -v docker-watchdog`:

```cron
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOME=/root

* * * * * root /usr/local/bin/docker-watchdog check
```

Production cron scheduling is managed by the system installer and uses `/opt/docker-watchdog`. Do not add a per-user XDG/npm directory to the production cron environment. Cron invokes the check once per minute. Watchdog output and errors are written to the project-root log file.

Remove the cron file to disable scheduling:

```bash
sudo rm /etc/cron.d/docker-watchdog
```

#### Updating and uninstalling

Updating the global npm package leaves the npm project root, `.env`, logs and state in place. The scheduler continues to call the same global command:

```bash
npm install --global @maralexofficial/docker-watchdog@latest
```

For a standalone npm-only installation, disable and remove its external scheduler before uninstalling. The npm uninstaller does not remove systemd units or cron files. When npm is paired with the canonical system installation, use `sudo docker-watchdog-uninstall`; the system uninstaller owns the scheduler and broker cleanup.

```bash
sudo systemctl disable --now docker-watchdog.timer
sudo rm -f /etc/systemd/system/docker-watchdog.timer /etc/systemd/system/docker-watchdog.service
sudo systemctl daemon-reload
# If cron was used instead:
sudo rm -f /etc/cron.d/docker-watchdog
```

Then run `docker-watchdog-uninstall` as the same user who installed the global npm package. It removes that user's npm project root, including `.env` and runtime data.

## Logs and troubleshooting

Docker Watchdog keeps two independent logs:

- `log/monitoring.log` (inside the project root) is the monitoring event log. It receives the same rendered message body as ntfy and SMTP. Container-related events include the Docker container name. It can be enabled without any notification integration.
- `log/watchdog.log` (inside the project root) is the technical application log. It records internal diagnostics and supports DEBUG, INFO, WARN and ERROR levels.

Control them independently with `MONITORING_LOG_ENABLED`, `MONITORING_LOG_FILE`, `WATCHDOG_LOG_ENABLED`, `WATCHDOG_LOG_FILE` and `WATCHDOG_LOG_LEVEL`. Both logs are enabled by default; either can be disabled without affecting the other. The application log's level also controls console output.

System installation:

```bash
sudo tail -f /opt/docker-watchdog/log/monitoring.log
sudo tail -f /opt/docker-watchdog/log/watchdog.log
sudo journalctl -u docker-watchdog.service -f
```

System installation (also used by the global npm CLI distribution):

```bash
sudo tail -f /opt/docker-watchdog/log/monitoring.log
sudo tail -f /opt/docker-watchdog/log/watchdog.log
```

Common checks:

1. Run `docker-watchdog status` and confirm that the root `.env` exists.
2. Validate that the Docker CLI is installed and that the executing user can access the Docker daemon.
3. Confirm that the target container has `watchdog.enable=true`.
4. For recovery, also confirm `watchdog.restart=true`.
5. Check the log for invalid configuration, Docker daemon errors, permission problems, notification HTTP failures or stale maintenance markers.
6. If checks overlap, the process lock causes the later invocation to exit without starting a second check.

## Related documentation

- [Complete .env reference, ntfy and SMTP setup](CONFIGURATION.md)
- [Installation and removal](../README.md#installation)
