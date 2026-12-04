#!/usr/bin/env bash
# Smoke tests for the openvpn-monitor image.
#
# Usage: tests/smoke-test.sh <image>
#
# Starts the image against a fake OpenVPN management interface and checks
# config generation, the web UI, static assets and the displayed VPN data.
set -euo pipefail

IMAGE="${1:?usage: $0 <image>}"
TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
PREFIX="ovm-smoke-$$"
NETWORK="${PREFIX}-net"
FAILED=0

cleanup() {
  docker ps -aq --filter "name=${PREFIX}" | xargs -r docker rm -f >/dev/null
  docker network rm "${NETWORK}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

pass() { echo "  ok:   $*"; }
fail() { echo "  FAIL: $*"; FAILED=1; }

check_contains() {  # <description> <haystack> <needle>
  if grep -qF -- "$3" <<<"$2"; then pass "$1"; else fail "$1 (missing: $3)"; fi
}
check_not_contains() {  # <description> <haystack> <needle>
  if grep -qF -- "$3" <<<"$2"; then fail "$1 (unexpected: $3)"; else pass "$1"; fi
}

# Runs the monitor container; prints its host port.
start_monitor() {  # <name> [docker run args...]
  local name="$1"; shift
  docker run -d --name "${PREFIX}-${name}" --network "${NETWORK}" -p 127.0.0.1::80 "$@" "${IMAGE}" >/dev/null
  docker port "${PREFIX}-${name}" 80/tcp | head -n1 | sed 's/.*://'
}

# Waits until the web UI answers; prints the page.
fetch_page() {  # <name> <port>
  local page
  for _ in $(seq 1 30); do
    if page="$(curl -fsS "http://127.0.0.1:$2/" 2>/dev/null)"; then
      echo "${page}"
      return 0
    fi
    sleep 1
  done
  echo "--- logs of $1 ---" >&2
  docker logs "${PREFIX}-$1" >&2 || true
  return 1
}

docker network create "${NETWORK}" >/dev/null

echo "Starting fake OpenVPN management interface"
docker run -d --name "${PREFIX}-openvpn" --network "${NETWORK}" --network-alias openvpn \
  -e FAKE_OPENVPN_PASSWORD=s3cret \
  -v "${TESTS_DIR}/fake-openvpn-management.py:/fake.py:ro" \
  --entrypoint python "${IMAGE}" /fake.py >/dev/null

# ---------------------------------------------------------------------------
echo "Test 1: configuration from environment variables"
port="$(start_monitor env \
  -e OPENVPNMONITOR_DEFAULT_SITE=SmokeTest \
  -e OPENVPNMONITOR_DEFAULT_DATETIMEFORMAT='%%d.%%m.%%Y %%H:%%M' \
  -e OPENVPNMONITOR_DEFAULT_MAPS=True \
  -e OPENVPNMONITOR_DEFAULT_MAPSHEIGHT=400 \
  -e OPENVPNMONITOR_SITES_0_ALIAS=Office \
  -e OPENVPNMONITOR_SITES_0_NAME=OfficeVPN \
  -e OPENVPNMONITOR_SITES_0_HOST=openvpn \
  -e OPENVPNMONITOR_SITES_0_PORT=5555 \
  -e OPENVPNMONITOR_SITES_0_PASSWORD=s3cret \
  -e OPENVPNMONITOR_SITES_0_SHOWDISCONNECT=True \
  -e OPENVPNMONITOR_SITES_1_NAME=Unreachable \
  -e OPENVPNMONITOR_SITES_1_HOST=does-not-exist.invalid \
  -e OPENVPNMONITOR_SITES_1_PORT=5555)"
page="$(fetch_page env "${port}")" || { fail "web UI did not come up"; exit 1; }
config="$(docker exec "${PREFIX}-env" cat /etc/openvpn-monitor/openvpn-monitor.conf)"
logs="$(docker logs "${PREFIX}-env" 2>&1)"

check_contains "global section"              "${config}" "[openvpn-monitor]"
check_contains "site name"                   "${config}" "site=SmokeTest"
check_contains "%% unescaped"                "${config}" "datetime_format=%d.%m.%Y %H:%M"
check_contains "MAPS -> enable_maps"         "${config}" "enable_maps=True"
check_contains "MAPSHEIGHT -> maps_height"   "${config}" "maps_height=400"
check_contains "ALIAS -> section name"       "${config}" "[Office]"
check_contains "SHOWDISCONNECT mapped"       "${config}" "show_disconnect=True"
check_contains "site without alias"          "${config}" "[Site 1]"
check_not_contains "password masked in generator output" \
  "$(grep -A30 '^Generated ' <<<"${logs}" | grep -B30 -m1 'Starting gunicorn' || true)" "s3cret"

check_contains "page title"                  "${page}" "SmokeTest OpenVPN Status Monitor"
check_contains "VPN name shown"              "${page}" "OfficeVPN"
check_contains "OpenVPN version via mgmt"    "${page}" "OpenVPN 2.6.14"
check_contains "client 1 listed"             "${page}" "smoke-client-one"
check_contains "client 2 listed"             "${page}" "smoke-user"
check_contains "client virtual address"      "${page}" "10.8.0.7"
check_contains "unreachable VPN reported"    "${page}" "Could not connect"
check_contains "map rendered"                "${page}" 'height:400px'

for asset in \
  dist/jquery/dist/jquery.min.js \
  dist/bootstrap3/dist/js/bootstrap.min.js \
  dist/tablesorter/dist/js/jquery.tablesorter.min.js \
  dist/leaflet/dist/leaflet.js \
  dist/leaflet.fullscreen/Control.FullScreen.js \
  dist/overlapping-marker-spiderfier-leaflet/dist/oms.js; do
  code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${port}/static/${asset}")"
  if [ "${code}" = 200 ]; then pass "asset ${asset}"; else fail "asset ${asset} (HTTP ${code})"; fi
done

# ---------------------------------------------------------------------------
echo "Test 2: bind-mounted configuration file is kept"
tmp="$(mktemp -d)"
cat > "${tmp}/openvpn-monitor.conf" <<'CONF'
[openvpn-monitor]
site=Mounted
datetime_format=%d/%m/%Y %H:%M:%S

[Mounted VPN]
name=MountedVPN
host=openvpn
port=5555
password=s3cret
CONF
chmod 644 "${tmp}/openvpn-monitor.conf"
port="$(start_monitor mounted -v "${tmp}/openvpn-monitor.conf:/etc/openvpn-monitor/openvpn-monitor.conf:ro")"
page="$(fetch_page mounted "${port}")" || { fail "web UI did not come up"; exit 1; }
check_contains "mounted config used"   "${page}" "Mounted OpenVPN Status Monitor"
check_contains "client listed"         "${page}" "smoke-client-one"
rm -rf "${tmp}"

# ---------------------------------------------------------------------------
echo "Test 3: starts without any configuration"
port="$(start_monitor plain)"
if fetch_page plain "${port}" >/dev/null; then pass "web UI answers"; else fail "web UI did not come up"; fi

echo
if [ "${FAILED}" -ne 0 ]; then
  echo "Smoke tests FAILED"
  exit 1
fi
echo "All smoke tests passed"
