# Security Policy

## Supported versions

Security fixes are applied to the current maintained source on the default branch. Published package versions may not contain the latest security fixes; check the release notes before deploying.

## Reporting a vulnerability

Please do not publish exploitable vulnerability details in a public issue.

Use GitHub's private vulnerability reporting for this repository when available. If private reporting is unavailable, contact the repository maintainer through a private channel listed on the maintainer's GitHub profile and include:

- affected version or commit;
- deployment profile (system, npm or container);
- concise impact description;
- reproducible steps or a proof of concept that does not affect third-party systems;
- any suggested mitigation.

Do not include production credentials, tokens, private keys or personal data in the report.

## Response expectations

The maintainer will acknowledge a report as soon as reasonably possible, assess severity and affected versions, and coordinate a fix and disclosure timeline with the reporter. No fixed response-time or remediation SLA is currently guaranteed.

## Scope and limitations

Docker Watchdog's privileged broker communicates with the Docker Engine. A compromise of the broker, Docker daemon or host root account can result in host-level compromise. The project does not claim that a green CI run or the restricted broker architecture constitutes a penetration test or security certification.
