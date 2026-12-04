# OpenVPN built from source, used as real server and client by tests/e2e-test.sh.
# Built by tests/build-openvpn.sh, which clones the source into the context.
#
# OpenVPN 2.4 needs OpenSSL 1.1 (ubuntu:20.04), newer releases build on
# ubuntu:24.04; build-openvpn.sh picks the base image.
ARG BASE_IMAGE=ubuntu:24.04
FROM ${BASE_IMAGE}

ENV DEBIAN_FRONTEND=noninteractive

RUN set -eu; \
  apt-get update -q; \
  apt-get install -yq --no-install-recommends \
    build-essential autoconf automake libtool pkg-config python3-docutils \
    libssl-dev liblzo2-dev liblz4-dev libcap-ng-dev iproute2 iputils-ping; \
  if apt-cache show libnl-genl-3-dev >/dev/null 2>&1; then \
    apt-get install -yq --no-install-recommends libnl-genl-3-dev; \
  fi; \
  rm -rf /var/lib/apt/lists/*

COPY . /src

RUN set -eu; \
  cd /src; \
  autoreconf -fi >/dev/null 2>&1; \
  ./configure -q --enable-iproute2 --disable-plugin-auth-pam --disable-plugin-down-root; \
  make -j"$(nproc)" >/dev/null; \
  make install >/dev/null; \
  cd /; rm -rf /src; \
  openvpn --version | head -n1
