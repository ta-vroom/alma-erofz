#!/usr/bin/env bash
set -euo pipefail

# Query AlmaLinux 10's baseos-source repository for the latest kernel SRPM EVR.
# Intended to run inside an almalinux:10 container (or host).

evr="$(
  dnf -q --enablerepo=baseos-source repoquery \
    --arch src \
    --latest-limit=1 \
    --qf '%{version}-%{release}\n' \
    kernel | tail -n 1 | tr -d '[:space:]'
)"

if [[ -z "${evr}" ]]; then
  echo "error: failed to retrieve latest kernel EVR from baseos-source" >&2
  exit 1
fi

if [[ ! "${evr}" =~ ^[0-9]+\.[0-9]+\.[0-9]+-.* ]]; then
  echo "error: unexpected kernel EVR format: '${evr}'" >&2
  exit 1
fi

printf '%s\n' "${evr}"
