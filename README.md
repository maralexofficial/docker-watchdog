# Table of contents

* [Preface](#preface)
* [About this repo](#about-this-repo)
* [Quick Overview](#quick-overview)
* [Installation](#installation)
* [Usage](#usage)
* [Authors](#authors)
* [License](#license)

# Preface

Docker Watchdog is a lightweight, Bash-based monitoring and recovery tool for Docker containers. It helps detect stopped or unhealthy containers, optionally attempts bounded recovery, coordinates with Watchtower updates and sends notifications through ntfy and SMTP email.

The project is designed for Linux servers and keeps configuration and runtime data in a clearly defined project directory.

# About this repo

This repository contains the complete Docker Watchdog implementation, including:

* A modular Bash runtime and command-line interface.
* Docker integration for container discovery, health checks and restart operations.
* Watchtower lifecycle-hook coordination to prevent false alerts and recovery attempts during image updates.
* Independent ntfy HTTP and SMTP email notification channels, including daily status reports and a generic manual delivery test.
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
| Notifications | Sends down, recovery and daily report notifications through ntfy, SMTP email or both. |
| Notification test | Sends a test message with `docker-watchdog notify-test`. |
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

Review the generated configuration before running checks:

```bash
nano ~/.local/share/docker-watchdog/.env
chmod 600 ~/.local/share/docker-watchdog/.env
docker-watchdog status
```

The npm installation does not create a systemd timer or cron schedule. Run it manually or configure an external scheduler. Run npm commands as the installing user, without `sudo`.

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
| `docker-watchdog notify-test` | Send a test notification using the configured ntfy settings. |
| `docker-watchdog ntfy-test` | Alias for `notify-test`. |

For a system installation:

```bash
sudo docker-watchdog status
sudo docker-watchdog check
sudo docker-watchdog notify-test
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

For npm, run `docker-watchdog notify-test` without `sudo`. The command sends a real message to the configured server and topic. It requires `NTFY_ENABLED=true`; a successful result confirms that the configured transport accepted the message. It does not require a Docker monitoring check.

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

The generic test command tests every enabled channel by default:

```bash
sudo docker-watchdog notify-test
sudo docker-watchdog notify-test ntfy
sudo docker-watchdog notify-test smtp
sudo docker-watchdog notify-test all
```

For npm installations, omit `sudo`. An explicitly requested but disabled channel is reported as an error. When no channel is enabled, the default command fails clearly. The command returns a non-zero exit status if any requested delivery fails.

See the [complete notification configuration guide](docs/CONFIGURATION.md#smtp-email-notifications) for all SMTP options and TLS details.

## Watchtower integration

To suppress false down alerts and restart attempts during Watchtower updates, enable lifecycle hooks and configure the shared maintenance volume and pre-/post-update labels. Follow the [Watchtower integration guide](docs/FEATURES.md#watchtower-update-coordination) for the complete Docker Compose example and requirements.

## Logs and scheduling

System installation:

```bash
sudo tail -f /opt/docker-watchdog/var/watchdog.log
sudo systemctl status docker-watchdog.timer
sudo journalctl -u docker-watchdog.service
```

npm installation (default project root):

```bash
tail -f ~/.local/share/docker-watchdog/var/watchdog.log
```

The system installer configures systemd, cron or manual mode. npm does not install a scheduler.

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
