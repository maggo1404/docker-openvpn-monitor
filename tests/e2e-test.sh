#!/usr/bin/env bash
# End-to-end test of the openvpn-monitor image against a real OpenVPN server
# with a real client (images from tests/build-openvpn.sh).
#
# Usage: tests/e2e-test.sh <monitor-image> <openvpn-server-image> [<openvpn-client-image>]
#
# In three rounds a client connects, sends pings through the tunnel while
# the monitor page is polled, and is then disconnected: (1) with the
# monitor's Disconnect button, (2) by a clean client exit, (3) by killing
# the client. Afterwards the OpenVPN server and the monitor must still be
# running, without tracebacks or server errors in their logs.
set -euo pipefail

MONITOR_IMAGE="${1:?usage: $0 <monitor-image> <openvpn-server-image> [<openvpn-client-image>]}"
SERVER_IMAGE="${2:?usage: $0 <monitor-image> <openvpn-server-image> [<openvpn-client-image>]}"
CLIENT_IMAGE="${3:-${SERVER_IMAGE}}"
PREFIX="ovm-e2e-$$"
NETWORK="${PREFIX}-net"
WORK="$(mktemp -d)"
FAILED=0

cleanup() {
  if [ "${FAILED}" -ne 0 ]; then
    for c in server client mon; do
      echo "--- logs of ${c} (tail) ---"
      docker logs "${PREFIX}-${c}" 2>&1 | tail -n 40 || true
    done
  fi
  docker ps -aq --filter "name=${PREFIX}" | xargs -r docker rm -f >/dev/null
  docker network rm "${NETWORK}" >/dev/null 2>&1 || true
  rm -rf "${WORK}"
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
running() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" = true ]; }
form_value() {  # <page> <input name>: value of the first hidden input with that name
  grep -o "name=\"$2\" value=\"[^\"]*\"" <<<"$1" | head -n1 | sed 's/.*value="//; s/"$//' || true
}

# ---------------------------------------------------------------------------
# PKI and configuration
# ---------------------------------------------------------------------------
PKI="${WORK}/pki"
mkdir -p "${PKI}"
cat > "${PKI}/ext.cnf" <<'EOF'
[server]
basicConstraints=CA:FALSE
keyUsage=digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
[client]
basicConstraints=CA:FALSE
keyUsage=digitalSignature
extendedKeyUsage=clientAuth
EOF
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 2 -subj /CN=e2e-ca \
  -keyout "${PKI}/ca.key" -out "${PKI}/ca.crt" 2>/dev/null
for name in server client; do
  openssl req -newkey rsa:2048 -nodes -subj "/CN=e2e-${name}" \
    -keyout "${PKI}/${name}.key" -out "${PKI}/${name}.csr" 2>/dev/null
  openssl x509 -req -sha256 -days 2 -in "${PKI}/${name}.csr" \
    -CA "${PKI}/ca.crt" -CAkey "${PKI}/ca.key" -CAcreateserial \
    -extfile "${PKI}/ext.cnf" -extensions "${name}" -out "${PKI}/${name}.crt" 2>/dev/null
done
# run as the calling user, so that the key file is not owned by root (CI runners are not root)
docker run --rm --user "$(id -u):$(id -g)" -v "${PKI}:/pki" "${SERVER_IMAGE}" \
  openvpn --genkey --secret /pki/ta.key >/dev/null 2>&1
echo s3cret > "${PKI}/mgmt.pw"
chmod 644 "${PKI}"/*

cat > "${WORK}/server.conf" <<'EOF'
port 1194
proto udp
dev tun
topology subnet
server 10.8.0.0 255.255.255.0
ca /pki/ca.crt
cert /pki/server.crt
key /pki/server.key
dh none
tls-crypt /pki/ta.key
keepalive 10 60
explicit-exit-notify 1
management 0.0.0.0 5555 /pki/mgmt.pw
verb 3
EOF
# remap-usr1: a client-kill makes the client exit instead of reconnecting
cat > "${WORK}/client.conf" <<'EOF'
client
proto udp
dev tun
remote openvpn 1194
nobind
ca /pki/ca.crt
cert /pki/client.crt
key /pki/client.key
remote-cert-tls server
tls-crypt /pki/ta.key
explicit-exit-notify 1
remap-usr1 SIGTERM
verb 3
EOF

# ---------------------------------------------------------------------------
# Containers
# ---------------------------------------------------------------------------
docker network create "${NETWORK}" >/dev/null
VPN_ARGS=(--cap-add NET_ADMIN --device /dev/net/tun --network "${NETWORK}" -v "${PKI}:/pki:ro")

openvpn_version() {  # <image>; "openvpn --version" exits with 1 on OpenVPN 2.4
  { docker run --rm "$1" openvpn --version || true; } | awk 'NR == 1 {print $2}'
}
server_version="$(openvpn_version "${SERVER_IMAGE}")"
client_version="$(openvpn_version "${CLIENT_IMAGE}")"
echo "End-to-end test: OpenVPN server ${server_version}, client ${client_version}"

docker run -d --name "${PREFIX}-server" --network-alias openvpn "${VPN_ARGS[@]}" \
  -v "${WORK}/server.conf:/server.conf:ro" "${SERVER_IMAGE}" openvpn --config /server.conf >/dev/null
for _ in $(seq 1 30); do
  docker logs "${PREFIX}-server" 2>&1 | grep -q 'Initialization Sequence Completed' && break
  sleep 1
done

docker run -d --name "${PREFIX}-mon" --network "${NETWORK}" -p 127.0.0.1::80 \
  -e OPENVPNMONITOR_DEFAULT_SITE=E2E \
  -e OPENVPNMONITOR_SITES_0_ALIAS=e2e \
  -e OPENVPNMONITOR_SITES_0_NAME=E2EVPN \
  -e OPENVPNMONITOR_SITES_0_HOST=openvpn \
  -e OPENVPNMONITOR_SITES_0_PORT=5555 \
  -e OPENVPNMONITOR_SITES_0_PASSWORD=s3cret \
  -e OPENVPNMONITOR_SITES_0_SHOWDISCONNECT=True \
  "${MONITOR_IMAGE}" >/dev/null
PORT="$(docker port "${PREFIX}-mon" 80/tcp | head -n1 | sed 's/.*://')"
JAR="${WORK}/cookies"
page() { curl -fsS -b "${JAR}" -c "${JAR}" "http://127.0.0.1:${PORT}/"; }
for _ in $(seq 1 30); do page >/dev/null 2>&1 && break; sleep 1; done

start_client() {
  docker rm -f "${PREFIX}-client" >/dev/null 2>&1 || true
  docker run -d --name "${PREFIX}-client" "${VPN_ARGS[@]}" \
    -v "${WORK}/client.conf:/client.conf:ro" "${CLIENT_IMAGE}" openvpn --config /client.conf >/dev/null
  for _ in $(seq 1 30); do
    docker logs "${PREFIX}-client" 2>&1 | grep -q 'Initialization Sequence Completed' && return 0
    sleep 1
  done
  return 1
}
wait_client_gone() {  # the client disappears from the monitor page
  local p
  for _ in $(seq 1 20); do
    if p="$(page)" && ! grep -qF e2e-client <<<"${p}"; then return 0; fi
    sleep 1
  done
  return 1
}

# ---------------------------------------------------------------------------
echo "Before any client connects"
if p="$(page)"; then pass "page loads"; else fail "page does not load"; exit 1; fi
check_contains     "server version shown"  "${p}" "OpenVPN ${server_version}"
check_not_contains "management reachable"  "${p}" "Could not connect"
check_not_contains "no client listed"      "${p}" "e2e-client"

for round in 1 2 3; do
  case "${round}" in
    1) echo "Round 1: connect, ping, disconnect with the monitor's Disconnect button" ;;
    2) echo "Round 2: connect, ping, client exits cleanly" ;;
    3) echo "Round 3: connect, ping, client is killed" ;;
  esac
  if start_client; then pass "client connected"; else fail "client did not connect"; continue; fi

  for _ in $(seq 1 5); do page >/dev/null || fail "page error while client connected"; done
  if docker exec "${PREFIX}-client" ping -c 20 -i 0.2 -W 2 10.8.0.1 >/dev/null; then
    pass "ping through the tunnel"; else fail "ping through the tunnel"; fi
  if docker exec "${PREFIX}-client" ping -c 3 -s 1300 -W 2 10.8.0.1 >/dev/null; then
    pass "large ping through the tunnel"; else fail "large ping through the tunnel"; fi

  if p="$(page)"; then pass "page loads with client"; else fail "page does not load with client"; continue; fi
  check_contains     "client listed"          "${p}" "e2e-client"
  check_contains     "client VPN address"     "${p}" "10.8.0.2"
  check_not_contains "management reachable"   "${p}" "Could not connect"

  case "${round}" in
    1)
      client_id="$(form_value "${p}" client_id)"
      code="$(curl -s -o /dev/null -w '%{http_code}' -b "${JAR}" -c "${JAR}" \
        -X POST "http://127.0.0.1:${PORT}/" \
        --data-urlencode "csrf_token=$(form_value "${p}" csrf_token)" \
        --data-urlencode "vpn_id=$(form_value "${p}" vpn_id)" \
        --data-urlencode "ip=$(form_value "${p}" ip)" \
        --data-urlencode "port=$(form_value "${p}" port)" \
        --data-urlencode "client_id=${client_id}" || true)"
      if [ "${code}" = 200 ]; then pass "Disconnect button answers 200"; else fail "Disconnect button answers ${code}"; fi
      for _ in $(seq 1 15); do running "${PREFIX}-client" || break; sleep 1; done
      check_contains "server got client-kill" "$(docker logs "${PREFIX}-server" 2>&1)" "CMD 'client-kill ${client_id}'"
      if running "${PREFIX}-client"; then fail "client still running after Disconnect"; else pass "client exited"; fi
      ;;
    2) docker stop -t 10 "${PREFIX}-client" >/dev/null ;;
    3) docker kill "${PREFIX}-client" >/dev/null ;;
  esac

  if [ "${round}" = 3 ]; then
    # the server only notices after the keepalive timeout; the page must still work
    if page >/dev/null; then pass "page loads after client was killed"; else fail "page error after client was killed"; fi
  elif wait_client_gone; then
    pass "client no longer listed"
  else
    fail "client still listed after disconnect"
  fi
done

# ---------------------------------------------------------------------------
echo "After all rounds"
if running "${PREFIX}-server"; then pass "OpenVPN server running"; else fail "OpenVPN server stopped"; fi
if running "${PREFIX}-mon"; then pass "monitor running"; else fail "monitor stopped"; fi
logs="$(docker logs "${PREFIX}-mon" 2>&1)"
check_not_contains "no traceback in monitor log"         "${logs}" "Traceback"
check_not_contains "no worker timeout in monitor log"    "${logs}" "WORKER TIMEOUT"
check_not_contains "no server error in monitor log"      "${logs}" "Internal Server Error"
check_not_contains "no assertion in OpenVPN server log"  "$(docker logs "${PREFIX}-server" 2>&1)" "Assertion failed"

echo
if [ "${FAILED}" -ne 0 ]; then
  echo "End-to-end test FAILED (server ${server_version}, client ${client_version})"
  exit 1
fi
echo "End-to-end test passed (server ${server_version}, client ${client_version})"
