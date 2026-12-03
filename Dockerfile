# syntax=docker/dockerfile:1

# ---------------------------------------------------------------------------
# Stage 1: fetch openvpn-monitor from GitHub (version from requirements.txt)
# and build its JavaScript/CSS assets. Runs on the build host only, its
# output is architecture independent.
# ---------------------------------------------------------------------------
FROM --platform=$BUILDPLATFORM node:24-trixie AS source

COPY requirements.txt /tmp/requirements.txt

RUN set -eu; \
  spec="$(sed -n 's/^git+\(.*\)#egg=openvpn-monitor$/\1/p' /tmp/requirements.txt)"; \
  repo="${spec%@*}"; ref="${spec##*@}"; \
  echo "Fetching ${repo} at ${ref}"; \
  git clone --depth 1 --branch "${ref}" "${repo}" /src; \
  rm -rf /src/.git; \
  cd /src; \
  yarn install --production --non-interactive --no-lockfile \
    --modules-folder openvpn_monitor/static/dist; \
  yarn cache clean

# ---------------------------------------------------------------------------
# Stage 2: runtime image
# ---------------------------------------------------------------------------
FROM python:3.14-slim-trixie

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    OPENVPNMONITOR_CONFIG_FILE=/etc/openvpn-monitor/openvpn-monitor.conf

COPY --from=source /src /tmp/openvpn-monitor
COPY requirements.txt /tmp/requirements.txt

RUN set -eu; \
  grep -v '#egg=openvpn-monitor$' /tmp/requirements.txt > /tmp/requirements-extra.txt; \
  pip install /tmp/openvpn-monitor -r /tmp/requirements-extra.txt; \
  rm -rf /tmp/openvpn-monitor /tmp/requirements*.txt

# GeoLite2 database (optional). Pass the MaxMind licence key as a build secret:
#   docker build --secret id=maxmind_license_key,env=MAXMIND_LICENSE_KEY .
COPY download-geoip.py /tmp/download-geoip.py
RUN --mount=type=secret,id=maxmind_license_key \
  python /tmp/download-geoip.py && rm /tmp/download-geoip.py

COPY generate-config.py entrypoint.sh /usr/local/bin/

EXPOSE 80

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

CMD ["gunicorn", "openvpn_monitor.app:application", "--bind", "0.0.0.0:80"]
