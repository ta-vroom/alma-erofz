#!/usr/bin/env bash
set -euo pipefail

# Query AlmaLinux 10's baseos-source repository for the latest kernel SRPM EVR.
# Intended to run inside an almalinux:10 container (or host).

raw_output="$(
  dnf -q --disablerepo='*' --enablerepo=baseos-source repoquery \
    --arch=src \
    --latest-limit=1 \
    --qf '%{version}-%{release}' \
    kernel
)"

evr="$(printf '%s\n' "${raw_output}" | awk 'NF' | tail -n 1 | tr -d '[:space:]')"

if [[ -z "${evr}" ]]; then
  echo "error: failed to retrieve latest kernel EVR from baseos-source" >&2
  echo "raw repoquery output:" >&2
  printf '%s\n' "${raw_output}" >&2
  echo "available repositories:" >&2
  dnf repolist --all >&2 || true
  exit 1
fi

if [[ ! "${evr}" =~ ^[0-9]+\.[0-9]+\.[0-9]+-.* ]]; then
  echo "error: unexpected kernel EVR format: '${evr}'" >&2
  exit 1
fi

printf '%s\n' "${evr}"
