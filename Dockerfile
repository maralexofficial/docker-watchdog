# syntax=docker/dockerfile:1.7
ARG BASE_IMAGE=debian:13-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0
FROM ${BASE_IMAGE}

ARG WATCHDOG_UID=10001
ARG WATCHDOG_GID=10001
ARG DEBIAN_SNAPSHOT=20261207T000000Z

ENV WATCHDOG_ROOT=/opt/docker-watchdog \
    WATCHDOG_DATA_DIR=/opt/docker-watchdog \
    WATCHDOG_BROKER_SOCKET=/run/docker-watchdog/broker.sock \
    WATCHDOG_CHECK_INTERVAL=60 \
    WATCHDOG_TIMEZONE=Europe/Berlin \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

RUN set -eux; \
    sed -i \
      -e "s|http://deb.debian.org/debian-security|http://snapshot.debian.org/archive/debian-security/${DEBIAN_SNAPSHOT}|" \
      -e "s|http://deb.debian.org/debian|http://snapshot.debian.org/archive/debian/${DEBIAN_SNAPSHOT}|" \
      /etc/apt/sources.list.d/debian.sources; \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99snapshot; \
    apt-get update; \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      bash ca-certificates coreutils curl findutils gawk grep hostname python3 sed tzdata util-linux; \
    rm -rf /var/lib/apt/lists/*; \
    groupadd --gid "${WATCHDOG_GID}" watchdog; \
    useradd --uid "${WATCHDOG_UID}" --gid "${WATCHDOG_GID}" \
      --home-dir /nonexistent --no-create-home --shell /usr/sbin/nologin watchdog

WORKDIR /opt/docker-watchdog

COPY --chown=0:0 bootstrap/ ./bootstrap/
COPY --chown=0:0 src/ ./src/
COPY --chown=0:0 docker-watchdog VERSION .env.example ./

COPY --chown=0:0 docker/entrypoint.sh /usr/local/bin/docker-watchdog-entrypoint
COPY --chown=0:0 docker/persistence-check.py /opt/docker-watchdog/docker/persistence-check.py
RUN chmod 0555 /usr/local/bin/docker-watchdog-entrypoint \
    && chmod -R a=rX /opt/docker-watchdog \
    && install -d -o "${WATCHDOG_UID}" -g "${WATCHDOG_GID}" -m 0750 \
       /opt/docker-watchdog/var /opt/docker-watchdog/var/states /opt/docker-watchdog/var/maintenance \
       /opt/docker-watchdog/log /run/docker-watchdog /tmp \
    && touch /opt/docker-watchdog/.env /run/docker-watchdog/broker.sock \
    && chmod 000 /opt/docker-watchdog/.env /run/docker-watchdog/broker.sock

USER ${WATCHDOG_UID}:${WATCHDOG_GID}
STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/docker-watchdog-entrypoint"]
