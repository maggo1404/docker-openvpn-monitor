#!/usr/bin/env python3
"""Render the openvpn-monitor configuration file from environment variables.

  OPENVPNMONITOR_DEFAULT_<PROPERTY>       -> [openvpn-monitor] section
  OPENVPNMONITOR_SITES_<INDEX>_<PROPERTY> -> one section per site
                                             (section name = ALIAS, else "Site <INDEX>")

Property names are lower-cased. A few well-known names without underscores
are mapped to the option names openvpn-monitor expects (e.g. MAPSHEIGHT ->
maps_height). If no such variable is set, an existing configuration file
(e.g. a bind-mounted one) is left untouched.
"""
import os
import re
import sys

CONFIG_FILE = os.environ.get('OPENVPNMONITOR_CONFIG_FILE',
                             '/etc/openvpn-monitor/openvpn-monitor.conf')
GEOIP_DATA = '/var/lib/GeoIP/GeoLite2-City.mmdb'

DEFAULT_ALIASES = {
    'datetimeformat': 'datetime_format',
    'mapsheight': 'maps_height',
    'enablemaps': 'enable_maps',
    'maps': 'enable_maps',
    'geoipdata': 'geoip_data',
}
SITE_ALIASES = {
    'showdisconnect': 'show_disconnect',
}

DEFAULT_RE = re.compile(r'^OPENVPNMONITOR_DEFAULT_(.+)$')
SITE_RE = re.compile(r'^OPENVPNMONITOR_SITES_([^_]+)_(.+)$')


def clean(value):
    # Older versions of this image required "%%" (confd escaping); accept both.
    return value.replace('%%', '%').replace('\n', ' ')


def main():
    defaults, sites = {}, {}
    for name, value in os.environ.items():
        if m := DEFAULT_RE.match(name):
            key = m.group(1).lower()
            defaults[DEFAULT_ALIASES.get(key, key)] = clean(value)
        elif m := SITE_RE.match(name):
            index, key = m.group(1), m.group(2).lower()
            sites.setdefault(index, {})[SITE_ALIASES.get(key, key)] = clean(value)

    if not defaults and not sites:
        if os.path.exists(CONFIG_FILE):
            print(f'Using existing configuration {CONFIG_FILE}', file=sys.stderr)
        else:
            print('No OPENVPNMONITOR_* variables set and no configuration file found; '
                  'openvpn-monitor will use its built-in defaults', file=sys.stderr)
        return

    if os.path.exists(GEOIP_DATA):
        defaults.setdefault('geoip_data', GEOIP_DATA)
    defaults.setdefault('datetime_format', '%d/%m/%Y %H:%M:%S')

    lines = ['[openvpn-monitor]']
    lines += [f'{k}={v}' for k, v in sorted(defaults.items())]
    for index in sorted(sites, key=lambda i: (not i.isdigit(), int(i) if i.isdigit() else 0, i)):
        site = dict(sites[index])
        section = site.pop('alias', None) or f'Site {index}'
        lines += ['', f'[{section}]']
        lines += [f'{k}={v}' for k, v in sorted(site.items())]

    os.makedirs(os.path.dirname(CONFIG_FILE), exist_ok=True)
    with open(CONFIG_FILE, 'w', encoding='utf-8') as f:
        f.write('\n'.join(lines) + '\n')

    print(f'Generated {CONFIG_FILE}:', file=sys.stderr)
    for line in lines:
        if line.lower().startswith('password='):
            line = 'password=********'
        print(f'  {line}', file=sys.stderr)


if __name__ == '__main__':
    main()
