# openvpn-monitor Docker image

[![build status][github-image]][github-url]

Multi-platform Docker image of the [web-based OpenVPN Monitor](https://github.com/furlongm/openvpn-monitor), published to the GitHub Container Registry:

```
docker pull ghcr.io/maggo1404/openvpn-monitor:latest
```

* `amd64` (`x86_64`)
* `arm64` (`aarch64`, `armv8`)

The bundled openvpn-monitor version is pinned in [`requirements.txt`](requirements.txt) (installed directly from its GitHub release tag). Dependabot checks it, the Python packages, the base images and the GitHub Actions every Friday evening and opens pull requests for updates; see [`.github/dependabot.yml`](.github/dependabot.yml).

## What is OpenVPN Monitor?

OpenVPN Monitor is a web-based utility that displays the status of OpenVPN servers. It includes information such as the usernames/hostnames connected, remote and VPN IP addresses, approximate locations (using GeoIP), traffic consumption and more.

## Usage

First, make sure OpenVPN is configured to open the management interface that the OpenVPN Monitor connects to. Edit the `openvpn.conf` file and add the following directive (choose port `5555` or any other of your preference):

```
management 127.0.0.1 5555
```

Note: if you're running OpenVPN in a container as well, allow for external connections with:

```
management 0.0.0.0 5555
```

All settings of OpenVPN Monitor can be dynamically configured via environment variables (rendered by `generate-config.py` at container start) without having to create a new image or bind-mounting the configuration file.

The environment variable are organized into two groups:

- `OPENVPNMONITOR_DEFAULT_<PROPERTY>`: populates the global `[openvpn-monitor]` section.
- `OPENVPNMONITOR_SITES_<INDEX>_<PROPERTY>`: populates each site section (the section is named after `ALIAS`, otherwise `Site <INDEX>`). **Note: if property contains underscores, like `datetime_format` and `show_disconnect`, you must pass those properties without the underscore. See example below.**

If the image was built with a MaxMind licence key, the GeoLite2 database is included and `geoip_data` is set automatically. The `datetime_format` defaults to `%d/%m/%Y %H:%M:%S` if none is provided. Everything else must be set and there is no whitelist of property names. This ensures compatibility of this image with future versions of OpenVPN monitor without too much maintenance.

If no `OPENVPNMONITOR_*` variable is set, the configuration file is not touched, so you can also bind-mount your own file to `/etc/openvpn-monitor/openvpn-monitor.conf`.

So a minimal and accessible, yet non-functional, version of OpenVPN Monitor can be reduced to:

```
docker run -p 80:80 --rm ghcr.io/maggo1404/openvpn-monitor
```

Let's add some configuration, including changing the page name, adding a logo, some geolocation features and two sites - one that connects to a running TCP OpenVPN server and another one to an UDP server.

Using the scheme above, the configuration is as simple as setting the appropriate environment variables:

```
docker run --name openvpn-monitor \
  -e OPENVPNMONITOR_DEFAULT_DATETIMEFORMAT="%%d/%%m/%%Y" \
  -e OPENVPNMONITOR_DEFAULT_LATITUDE=-37 \
  -e OPENVPNMONITOR_DEFAULT_LOGO=logo.jpg \
  -e OPENVPNMONITOR_DEFAULT_LONGITUDE=144 \
  -e OPENVPNMONITOR_DEFAULT_ENABLEMAPS=True \
  -e OPENVPNMONITOR_DEFAULT_MAPSHEIGHT=500 \
  -e OPENVPNMONITOR_DEFAULT_SITE=Test \
  -e OPENVPNMONITOR_SITES_0_ALIAS=UDP \
  -e OPENVPNMONITOR_SITES_0_HOST=openvpn-udp \
  -e OPENVPNMONITOR_SITES_0_NAME=UDP \
  -e OPENVPNMONITOR_SITES_0_PORT=5555 \
  -e OPENVPNMONITOR_SITES_0_SHOWDISCONNECT=True \
  -e OPENVPNMONITOR_SITES_1_ALIAS=TCP \
  -e OPENVPNMONITOR_SITES_1_HOST=openvpn-udp \
  -e OPENVPNMONITOR_SITES_1_NAME=TCP \
  -e OPENVPNMONITOR_SITES_1_PORT=5555 \
  -p 80:80 ghcr.io/maggo1404/openvpn-monitor
```

Now OpenVPN Monitor should be accessible via http://127.0.0.1:80.

*Note that for the `logo.jpg` to be readable, you need to bind-mount it or pass an URL instead. The datetime format may be written with single `%` or, as in older versions of this image, escaped as `%%`.*

## Building

```
docker build -t openvpn-monitor .
# with GeoIP data:
MAXMIND_LICENSE_KEY=... docker build --secret id=maxmind_license_key,env=MAXMIND_LICENSE_KEY -t openvpn-monitor .
```

Smoke tests (config generation, web UI, static assets and a fake OpenVPN management interface) can be run locally against any image:

```
tests/smoke-test.sh openvpn-monitor
```

End-to-end tests run the image against a real OpenVPN server with a real client: in three rounds the client connects, pings through the tunnel while the page is polled, and is disconnected with the monitor's Disconnect button, by a clean exit and by being killed. Server and monitor must keep running without errors. OpenVPN is compiled from its official source (`latest` = newest stable release):

```
tests/build-openvpn.sh 2.4.8 e2e-openvpn:old
tests/build-openvpn.sh latest e2e-openvpn:new
tests/e2e-test.sh openvpn-monitor e2e-openvpn:new e2e-openvpn:old   # server, client
```

The GitHub Actions workflow builds every push and pull request, runs the smoke tests against the amd64 image, runs the end-to-end tests with OpenVPN 2.4.8 and the latest release (every server/client combination), builds all platforms and publishes images from `master` and tags to `ghcr.io` only if all tests pass. Set the repository secret `MAXMIND_LICENSE_KEY` to include the GeoLite2 database.

## License

MIT

[github-image]: https://github.com/maggo1404/docker-openvpn-monitor/actions/workflows/build.yaml/badge.svg
[github-url]: https://github.com/maggo1404/docker-openvpn-monitor/actions
