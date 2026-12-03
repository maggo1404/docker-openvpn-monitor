#!/bin/sh
set -e

/usr/local/bin/generate-config.py

exec "$@"
