# Table of contents

* [Preface](#preface)
* [About this repo](#about-this-repo)
* [Quick Overview](#quick-overview)
* [Installation](#installation)
* [Usage](#usage)
* [Authors](#authors)
* [License](#license)

# Preface

Docker Watchdog is a lightweight, Bash-based monitoring and recovery tool for Docker containers. It helps detect stopped or unhealthy containers, optionally attempts bounded recovery, coordinates with Watchtower updates and writes monitoring events to its own log and can additionally send notifications through ntfy and SMTP email.

The project is designed for Linux servers. Configuration, runtime state and logs are kept inside the project directory; both logs are stored in its dedicated `log/` folder.

# About this repo

This repository contains the complete Docker Watchdog implementation, including:

* A modular Bash runtime and command-line interface.
* Docker integration for container discovery, health checks and restart operations.
* Watchtower lifecycle-hook coordination to prevent false alerts and recovery attempts during image updates.
* An independent monitoring event log plus optional ntfy HTTP and SMTP email channels, including daily status reports and a generic manual delivery test.
* A guided system installer and confirmation-protected uninstaller.
* An optional npm distribution wrapper around the existing Bash implementation.

The project does not replace Docker or Watchtower. It complements them with monitoring and controlled recovery.

# Quick Overview

| Feature | Description |
|---|---|
| Container monitoring | Monitors containers labelled `watchdog.enable=true`. |
| Automatic recovery | Restarts containers only when `watchdog.restart=true` is also set. |
| Recovery protection | Limits consecutive attempts and applies a per-container cooldown. |
| Watchtower coordination | Suppresses alerts and recovery while a valid lifecycle maintenance marker exists. |
| Notifications | Writes down, recovery and daily report events to the monitoring log and optionally sends them through ntfy, SMTP email or both. |
| Notification test | Sends a test message with `docker-watchdog notify-test`. |
| Daily report test | Sends a clearly marked placeholder daily report with `docker-watchdog report-test`. |
| Scheduling | Supports systemd timer, cron or manual checks with the system installer. |
| Configuration | Reads `.env` directly from the Docker Watchdog project root. |

Detailed documentation:

* [Configuration reference](docs/CONFIGURATION.md) — every supported `.env` setting, defaults, paths, ntfy and SMTP authentication.
* [Features and operating guide](docs/FEATURES.md) — monitoring behavior, Docker labels, recovery, Watchtower, notifications, CLI and troubleshooting.

# Installation

## Recommended: system installer

The primary installation method is the official Bash installer. One command downloads the project, creates the installation directory, prepares a secure `.env` file and registers the CLI:

```bash
curl -fsSL https://raw.githubusercontent.com/maralexofficial/docker-watchdog/main/install.sh | sudo bash
```

The default project root is `/opt/docker-watchdog`; the command is installed as `/usr/local/bin/docker-watchdog`. Git is not required. During installation, choose one scheduling method:

* **systemd timer (recommended):** runs a check every minute and starts automatically after boot.
* **Cron:** installs a one-minute schedule in `/etc/cron.d/docker-watchdog`.
* **Manual:** does not configure an automatic schedule.

The installer preserves an existing `.env` and runtime data when run again.

After installation, review the configuration:

```bash
sudo nano /opt/docker-watchdog/.env
sudo docker-watchdog status
```

The `.env` file always resides directly in the project root. Keep it private; it may contain ntfy and SMTP credentials.

## Alternative: npm

Requirements: Linux, Node.js 22 or newer, Bash, Docker CLI and `curl` when ntfy or SMTP notifications are enabled.

```bash
npm install --global @maralexofficial/docker-watchdog
docker-watchdog help
```

On first launch, npm creates a private project root at `~/.local/share/docker-watchdog` and creates `.env` directly inside it. If `XDG_DATA_HOME` is set, the root is `$XDG_DATA_HOME/docker-watchdog`. For an intentional custom project root, set `DOCKER_WATCHDOG_HOME`; `.env` still remains directly inside that root.

The generated default configuration is valid and can be used without editing. Notifications are disabled by default; both log outputs are enabled. Edit the file only when you want to change these defaults or configure optional integrations:

```bash
nano ~/.local/share/docker-watchdog/.env
chmod 600 ~/.local/share/docker-watchdog/.env
docker-watchdog status
```

On every npm launcher start, Docker Watchdog compares the existing `.env` with the packaged `.env.example` and appends missing settings automatically. Existing values and unknown legacy settings are preserved. Before changing the file, it creates a private `.env.backup-*` copy; the migrated `.env` and backup are kept at permission mode `0600`. No manual `.env` repair is normally required after an npm update.

The npm installation does not create a systemd timer or cron schedule. Run it manually or configure an external scheduler. The [npm scheduling guide](#scheduling-an-npm-installation) below explains how to set up a systemd timer (recommended) or cron. Run npm commands as the installing user, without `sudo`.

## Complete removal

System installation:

```bash
sudo docker-watchdog-uninstall
```

npm installation:

```bash
docker-watchdog-uninstall
```

Both uninstallers display the affected paths and require the exact confirmation `REMOVE`. The system uninstaller removes its scheduler, command links, project directory, `.env` and runtime data. The npm uninstaller removes the global npm package and its per-user project root, including configuration and runtime data.

Neither uninstaller removes or modifies Docker containers, images, volumes or Docker daemon configuration. If both installation methods are present, remove each separately.

# Usage

## Docker labels

Add the labels to each Compose service that should be monitored:

```yaml
services:
  app:
    image: your-image:latest
    labels:
      watchdog.enable: "true"
      watchdog.restart: "true"
```

* `watchdog.enable=true` includes the container in monitoring.
* `watchdog.restart=true` opts the container into automatic recovery.
* Omit the restart label or set it to `false` to monitor and notify without automatic restarts.

Apply the labels by recreating the relevant container.

## CLI commands

The command name is always `docker-watchdog`, regardless of installation method.

| Command | Description |
|---|---|
| `docker-watchdog help` | Display CLI help. |
| `docker-watchdog status` | Show the project root and configuration status. |
| `docker-watchdog version` | Display the installed version. |
| `docker-watchdog check` | Run one monitoring and recovery check. |
| `docker-watchdog notify-test` | Test all enabled outputs, or select `log`, `ntfy`, `smtp` or `all`. |
| `docker-watchdog report-test` | Send a placeholder daily report to all enabled outputs, or select one output. |

For a system installation:

```bash
sudo docker-watchdog status
sudo docker-watchdog check
sudo docker-watchdog notify-test
sudo docker-watchdog report-test
```

For npm, run the commands as the installing user and omit `sudo`.

## Configure ntfy

Edit the `.env` file directly inside the project root. A token-based configuration looks like this:

```dotenv
NTFY_ENABLED=true
NTFY_SERVER=https://ntfy.example.net
NTFY_TOPIC=docker-monitoring
NTFY_TOKEN=tk_replace_with_your_token
NTFY_PRIORITY=4
NTFY_TAGS=warning
NTFY_TIMEOUT=10
```

Alternatively, use Basic Auth by setting both `NTFY_USERNAME` and `NTFY_PASSWORD`, and leave `NTFY_TOKEN` empty. Do not configure both authentication methods.

Send a test message:

```bash
sudo docker-watchdog notify-test
```

For npm, omit `sudo`. The generic command tests all enabled outputs by default; append `log`, `ntfy`, `smtp` or `all` to select the output(s). It returns a non-zero exit status if a delivery fails and does not require a Docker monitoring check.

See the [ntfy configuration and troubleshooting guide](docs/CONFIGURATION.md#ntfy-notifications) for all settings, authentication details and troubleshooting.

## Configure SMTP email

SMTP is configured independently from ntfy. Both channels can be enabled at the same time. Add the following to the project-root `.env` and replace the example values:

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

Use `SMTP_SECURITY=starttls` for STARTTLS (normally port 587), `ssl` for implicit TLS (normally port 465), or `none` only on a trusted network. Multiple recipients can be separated with commas. Keep SMTP credentials private and do not commit them.

## Test notification delivery

The generic test command tests every enabled output by default:

```bash
sudo docker-watchdog notify-test
sudo docker-watchdog notify-test ntfy
sudo docker-watchdog notify-test smtp
sudo docker-watchdog notify-test log
sudo docker-watchdog notify-test all
```

For npm installations, omit `sudo`. An explicitly requested but disabled output is reported as an error. When all three outputs are disabled, the default command fails clearly. The command returns a non-zero exit status if any requested delivery fails.

See the [complete notification configuration guide](docs/CONFIGURATION.md#smtp-email-notifications) for all SMTP options and TLS details.

## Test daily report delivery

Send a complete sample daily report containing clearly marked placeholder values:

```bash
sudo docker-watchdog report-test
sudo docker-watchdog report-test ntfy
sudo docker-watchdog report-test smtp
sudo docker-watchdog report-test log
sudo docker-watchdog report-test all
```

For npm installations, omit `sudo`. With no argument, the command sends the sample report through every enabled output. Select `log`, `ntfy` or `smtp` to test one output; `all` tests every enabled output. A requested disabled output is an error. The report is explicitly marked as test data and does not query Docker, write event history, or mark the real daily report as sent.

## Logging

Docker Watchdog maintains two independent logs:

- **Monitoring event log** (`log/monitoring.log`): contains the same rendered event message body sent to ntfy, SMTP or another notification integration. Container-related events always include the Docker container name. This log can be enabled without enabling any notification service.
- **Application log** (`log/watchdog.log`): technical diagnostics from the watchdog runtime. Configure its level with `WATCHDOG_LOG_LEVEL=DEBUG|INFO|WARN|ERROR`; disable its console and file output with `WATCHDOG_LOG_ENABLED=false`.

Both outputs can be disabled independently. The defaults enable both logs and disable ntfy/SMTP.

```dotenv
MONITORING_LOG_ENABLED=true
MONITORING_LOG_FILE=./log/monitoring.log
WATCHDOG_LOG_ENABLED=true
WATCHDOG_LOG_FILE=./log/watchdog.log
WATCHDOG_LOG_LEVEL=INFO
```

View them separately:

```bash
tail -f /opt/docker-watchdog/log/monitoring.log
tail -f /opt/docker-watchdog/log/watchdog.log
```
## Watchtower integration

To suppress false down alerts and restart attempts during Watchtower updates, enable lifecycle hooks and configure the shared maintenance volume and pre-/post-update labels. Follow the [Watchtower integration guide](docs/FEATURES.md#watchtower-update-coordination) for the complete Docker Compose example and requirements.

## Logs and scheduling

System installation:

```bash
sudo tail -f /opt/docker-watchdog/log/monitoring.log
sudo tail -f /opt/docker-watchdog/log/watchdog.log
sudo systemctl status docker-watchdog.timer
sudo journalctl -u docker-watchdog.service
```

npm installation (default project root):

```bash
tail -f ~/.local/share/docker-watchdog/log/monitoring.log
tail -f ~/.local/share/docker-watchdog/log/watchdog.log
```

The system installer configures systemd, cron or manual mode. npm does not install a scheduler. For npm installations, configure one external scheduler if you want recurring checks; do not enable both systemd and cron for the same installation.

### Scheduling an npm installation

The examples below assume that the global npm package was installed by `root`, so the npm project root is `/root/.local/share/docker-watchdog` and the scheduler runs as `root`. This is a common setup on Docker hosts because the watchdog needs permission to inspect and restart containers. If you installed npm as another user, run the scheduler as that same user, use that user's home directory, and ensure the account has the required Docker permissions. Do not mix a root npm installation with a non-root scheduler (or the reverse): each user has a separate npm project root and `.env`.

First, verify the command path and initialize the project root by running a harmless command as the installation user:

```bash
command -v docker-watchdog
docker-watchdog status
```

Keep the absolute path printed by `command -v`; use it in the `ExecStart=` or cron command below. The first launch creates the private project root and `.env`. Review the configuration before enabling scheduled checks:

```bash
nano /root/.local/share/docker-watchdog/.env
chmod 600 /root/.local/share/docker-watchdog/.env
docker-watchdog check
```

The manual check confirms that the configuration and Docker access work before automation is enabled.

#### Option 1: systemd timer (recommended)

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

Replace `/usr/local/bin/docker-watchdog` with the exact absolute path returned by `command -v docker-watchdog`. If your installation deliberately uses `XDG_DATA_HOME` or `DOCKER_WATCHDOG_HOME`, add the corresponding `Environment=` line(s) to this service so systemd uses the same project root as your interactive shell. For example:

```ini
Environment=XDG_DATA_HOME=/root/.local/share
# Or, instead, use a custom project root:
# Environment=DOCKER_WATCHDOG_HOME=/srv/docker-watchdog
```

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

Load and enable the timer:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now docker-watchdog.timer
```

Check its state and execution logs:

```bash
sudo systemctl status docker-watchdog.timer
sudo systemctl list-timers docker-watchdog.timer
sudo journalctl -u docker-watchdog.service -f
```

The timer starts one minute after boot and schedules a check every minute. The service is a oneshot process; it exits after each check. Docker Watchdog's process lock prevents overlapping checks.

To stop automatic checks, disable the timer:

```bash
sudo systemctl disable --now docker-watchdog.timer
```

#### Option 2: cron

Use cron instead of systemd, not alongside it. Create `/etc/cron.d/docker-watchdog` and replace the executable path with the absolute path returned by `command -v docker-watchdog`:

```cron
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOME=/root

* * * * * root /usr/local/bin/docker-watchdog check
```

If you use `XDG_DATA_HOME` or `DOCKER_WATCHDOG_HOME`, add the same values to this cron file, for example:

```cron
DOCKER_WATCHDOG_HOME=/srv/docker-watchdog
```

Cron runs the check once per minute. Watchdog output and errors are recorded in its project-root log file; cron's own mail behavior depends on the host's cron configuration.

To disable cron scheduling, remove the file:

```bash
sudo rm /etc/cron.d/docker-watchdog
```

#### Updating or uninstalling an npm installation

Updating the global package does not remove the npm project root, `.env`, logs or state. The scheduler continues to call the same global command after an npm update:

```bash
npm install --global @maralexofficial/docker-watchdog@latest
```

Before removing the npm installation, stop and remove the external scheduler first. The npm uninstaller does not manage systemd units or cron files:

```bash
sudo systemctl disable --now docker-watchdog.timer
sudo rm -f /etc/systemd/system/docker-watchdog.timer /etc/systemd/system/docker-watchdog.service
sudo systemctl daemon-reload
# If you used cron instead:
sudo rm -f /etc/cron.d/docker-watchdog
```

Then run `docker-watchdog-uninstall` as the same user who installed the global npm package. The uninstaller removes that user's npm project root, including `.env` and runtime data.

## Development and package publication

Run the test suite:

```bash
bash tests/run.sh
bash tests/npm-cli.sh
npm pack --dry-run
```

The public npm package is scoped as `@maralexofficial/docker-watchdog`. Maintainers can publish after authenticating with an authorized npm account:

```bash
npm login
npm whoami
npm publish --access public
```

Do not commit npm tokens or credentials. npm publishing may require two-factor authentication or an appropriately configured granular access token.

# Authors

* [maralexofficial](https://github.com/maralexofficial)

# License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.
