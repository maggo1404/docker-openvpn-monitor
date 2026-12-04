#!/usr/bin/env bash
# Builds a Docker image with OpenVPN compiled from the official source.
#
# Usage: tests/build-openvpn.sh <version|latest> <image-tag>
#
# "latest" resolves to the newest stable release tag (vX.Y.Z) of
# https://github.com/OpenVPN/openvpn. The resolved version is printed on
# the last line of stdout.
#
# E2E_BASE_PREFIX (optional) is put in front of the ubuntu base image name,
# e.g. to use a registry mirror; E2E_BUILD_NETWORK (optional) sets the
# network of the docker build (default: default).
set -euo pipefail

VERSION="${1:?usage: $0 <version|latest> <image-tag>}"
TAG="${2:?usage: $0 <version|latest> <image-tag>}"
REPO="https://github.com/OpenVPN/openvpn.git"
TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"

if [ "${VERSION}" = latest ]; then
  VERSION="$(git ls-remote --tags --refs "${REPO}" \
    | sed -n 's#.*refs/tags/v\([0-9]*\.[0-9]*\.[0-9]*\)$#\1#p' | sort -V | tail -n1)"
  [ -n "${VERSION}" ] || { echo "could not resolve the latest OpenVPN release" >&2; exit 1; }
fi

case "${VERSION}" in
  2.4.*) base="ubuntu:20.04" ;;  # needs OpenSSL 1.1
  *)     base="ubuntu:24.04" ;;
esac

src="$(mktemp -d)"
trap 'rm -rf "${src}"' EXIT
echo "Building OpenVPN ${VERSION} on ${base} as ${TAG}" >&2
git -c advice.detachedHead=false clone -q --depth 1 --branch "v${VERSION}" "${REPO}" "${src}"
rm -rf "${src}/.git"

docker build -q \
  --build-arg BASE_IMAGE="${E2E_BASE_PREFIX:-}${base}" \
  --network "${E2E_BUILD_NETWORK:-default}" \
  -f "${TESTS_DIR}/openvpn.Dockerfile" -t "${TAG}" "${src}" >&2

echo "${VERSION}"
