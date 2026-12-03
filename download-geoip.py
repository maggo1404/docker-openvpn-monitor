#!/usr/bin/env python3
"""Download the MaxMind GeoLite2-City database at build time (optional).

The licence key is read from the BuildKit secret "maxmind_license_key";
without it the download is skipped and the image is built without GeoIP data.
"""
import io
import os
import tarfile
import urllib.parse
import urllib.request

SECRET = '/run/secrets/maxmind_license_key'
TARGET = '/var/lib/GeoIP'

os.makedirs(TARGET, exist_ok=True)
key = open(SECRET).read().strip() if os.path.exists(SECRET) else ''
if not key:
    print('No MaxMind licence key given, skipping GeoLite2 download')
    raise SystemExit(0)

url = 'https://download.maxmind.com/app/geoip_download?' + urllib.parse.urlencode(
    {'edition_id': 'GeoLite2-City', 'license_key': key, 'suffix': 'tar.gz'})
with urllib.request.urlopen(url) as response:
    archive = io.BytesIO(response.read())
with tarfile.open(fileobj=archive, mode='r:gz') as tar:
    member = next(m for m in tar.getmembers() if m.name.endswith('GeoLite2-City.mmdb'))
    member.name = 'GeoLite2-City.mmdb'
    tar.extract(member, TARGET, filter='data')
print(f'GeoLite2-City database installed to {TARGET}')
