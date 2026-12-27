#!/usr/bin/env bash
set -euo pipefail

# Download AlmaLinux 10's kernel SRPM, enable CONFIG_EROFS_FS_ZIP_ZSTD=y,
# patch kernel.spec with .erofz buildid and slim build flags, and repack
# a new .src.rpm. Intended to run inside an almalinux:10 container.

EVR=""
OUT_DIR="./out"

usage() {
  cat <<'EOF'
Usage: build-srpm.sh [--evr <version-release>] [--out-dir <dir>]

Options:
  --evr <version-release>  Specific AlmaLinux 10 kernel EVR to download
                           (defaults to latest in baseos-source).
  --out-dir <dir>          Directory to write the patched .src.rpm (default: ./out).
  -h, --help               Show this help message.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --evr)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "error: --evr requires a value" >&2
        exit 1
      fi
      EVR="$2"
      shift 2
      ;;
    --out-dir)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "error: --out-dir requires a value" >&2
        exit 1
      fi
      OUT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

ensure_tools() {
  local missing=0
  if ! command -v rpmbuild >/dev/null 2>&1; then
    missing=1
  fi
  if ! command -v rpmdev-setuptree >/dev/null 2>&1; then
    missing=1
  fi
  if ! dnf download --help >/dev/null 2>&1; then
    missing=1
  fi

  if [[ "${missing}" -eq 1 ]]; then
    echo "==> Installing minimal SRPM build tools..."
    dnf -y install --setopt=install_weak_deps=False \
      dnf-plugins-core rpm-build rpmdevtools
  fi
}

set_kconfig() {
  local file="$1"
  local key="$2"
  local value="$3"

  touch "${file}"
  if grep -Eq "^(# ${key} is not set|${key}=.*)$" "${file}"; then
    sed -i -E "s|^(# ${key} is not set|${key}=.*)$|${key}=${value}|" "${file}"
  else
    printf '%s=%s\n' "${key}" "${value}" >> "${file}"
  fi
}

set_spec_flag() {
  local spec="$1"
  local flag="$2"
  local value="$3"
  local matched=0

  if grep -Eq "^%(define|global)[[:space:]]+with_${flag}[[:space:]]" "${spec}"; then
    sed -i -E \
      "s|^%(define|global)[[:space:]]+with_${flag}[[:space:]].*|%define with_${flag} ${value}|" \
      "${spec}"
    echo "    [patched macro] with_${flag} -> ${value}"
    matched=1
  fi

  if grep -Eq "^%bcond_(with|without)[[:space:]]+${flag}([[:space:]]|$)" "${spec}"; then
    local bcond_directive
    if [[ "${value}" == "1" ]]; then
      bcond_directive="%bcond_without"
    else
      bcond_directive="%bcond_with"
    fi
    sed -i -E \
      "s|^%bcond_(with|without)[[:space:]]+${flag}([[:space:]]|$)|${bcond_directive} ${flag}\2|" \
      "${spec}"
    echo "    [patched bcond] ${flag} -> ${bcond_directive} ${flag}"
    matched=1
  fi

  if [[ "${matched}" -eq 0 ]]; then
    echo "    [warning] flag '${flag}' not found in SPECS/kernel.spec" >&2
  fi
}

ensure_tools

TOPDIR="$(mktemp -d)"
DL_DIR="${TOPDIR}/download"
cleanup() {
  rm -rf "${TOPDIR}"
}
trap cleanup EXIT

mkdir -p \
  "${TOPDIR}/BUILD" \
  "${TOPDIR}/RPMS" \
  "${TOPDIR}/SOURCES" \
  "${TOPDIR}/SPECS" \
  "${TOPDIR}/SRPMS" \
  "${DL_DIR}" \
  "${OUT_DIR}"

if [[ -n "${EVR}" ]]; then
  TARGET_PKG="kernel-${EVR}"
else
  TARGET_PKG="kernel"
fi

echo "==> Downloading ${TARGET_PKG} SRPM from baseos-source..."
dnf -y download --enablerepo=baseos-source --source --destdir "${DL_DIR}" "${TARGET_PKG}"

mapfile -t DOWNLOADED_SRPMS < <(find "${DL_DIR}" -maxdepth 1 -name '*.src.rpm' | sort)
if [[ "${#DOWNLOADED_SRPMS[@]}" -ne 1 ]]; then
  echo "error: expected 1 downloaded SRPM, found ${#DOWNLOADED_SRPMS[@]}" >&2
  exit 1
fi
ORIG_SRPM="${DOWNLOADED_SRPMS[0]}"
echo "==> Downloaded: $(basename "${ORIG_SRPM}")"

echo "==> Unpacking SRPM into ${TOPDIR}..."
rpm --define "_topdir ${TOPDIR}" -ivh "${ORIG_SRPM}"

RHEL_CFG="${TOPDIR}/SOURCES/kernel-x86_64-rhel.config"
LOCAL_CFG="${TOPDIR}/SOURCES/kernel-local"
SPEC="${TOPDIR}/SPECS/kernel.spec"

if [[ ! -f "${RHEL_CFG}" ]]; then
  echo "error: expected config file not found: ${RHEL_CFG}" >&2
  exit 1
fi

if [[ ! -f "${SPEC}" ]]; then
  echo "error: expected spec file not found: ${SPEC}" >&2
  exit 1
fi

echo "==> Enabling CONFIG_EROFS_FS_ZIP_ZSTD=y..."
set_kconfig "${RHEL_CFG}" "CONFIG_EROFS_FS_ZIP" "y"
set_kconfig "${RHEL_CFG}" "CONFIG_EROFS_FS_ZIP_ZSTD" "y"
set_kconfig "${LOCAL_CFG}" "CONFIG_EROFS_FS_ZIP_ZSTD" "y"

grep -qx 'CONFIG_EROFS_FS_ZIP_ZSTD=y' "${RHEL_CFG}" || {
  echo "error: CONFIG_EROFS_FS_ZIP_ZSTD=y missing in ${RHEL_CFG}" >&2
  exit 1
}
grep -qx 'CONFIG_EROFS_FS_ZIP_ZSTD=y' "${LOCAL_CFG}" || {
  echo "error: CONFIG_EROFS_FS_ZIP_ZSTD=y missing in ${LOCAL_CFG}" >&2
  exit 1
}
grep -qx 'CONFIG_EROFS_FS_ZIP=y' "${RHEL_CFG}" || {
  echo "error: CONFIG_EROFS_FS_ZIP=y missing in ${RHEL_CFG}" >&2
  exit 1
}

echo "==> Patching SPECS/kernel.spec..."
if grep -Eq '^%(define|global)[[:space:]]+buildid[[:space:]]' "${SPEC}"; then
  sed -i -E 's|^%(define|global)[[:space:]]+buildid[[:space:]].*|%define buildid .erofz|' "${SPEC}"
  echo "    [patched macro] buildid -> .erofz"
else
  sed -i '1i %define buildid .erofz' "${SPEC}"
  echo "    [inserted line 1] %define buildid .erofz"
fi

set_spec_flag "${SPEC}" "baseonly" "1"
set_spec_flag "${SPEC}" "debug" "0"
set_spec_flag "${SPEC}" "debuginfo" "0"
set_spec_flag "${SPEC}" "doc" "0"
set_spec_flag "${SPEC}" "kabichk" "0"
set_spec_flag "${SPEC}" "cross_headers" "0"
set_spec_flag "${SPEC}" "zfcpdump" "0"

echo "==> Relevant kernel.spec macro summary:"
grep -nE '^%(define|global)[[:space:]]+(buildid|with_(baseonly|debug|debuginfo|doc|kabichk|cross_headers|zfcpdump))[[:space:]]|^%bcond_(with|without)[[:space:]]+(baseonly|debug|debuginfo|doc|kabichk|cross_headers|zfcpdump)([[:space:]]|$)' "${SPEC}" || true

echo "==> Repacking patched SRPM..."
rpmbuild --define "_topdir ${TOPDIR}" -bs "${SPEC}"

mapfile -t BUILT_SRPMS < <(find "${TOPDIR}/SRPMS" -maxdepth 1 -name '*.src.rpm' | sort)
if [[ "${#BUILT_SRPMS[@]}" -ne 1 ]]; then
  echo "error: expected 1 built SRPM, found ${#BUILT_SRPMS[@]}" >&2
  exit 1
fi
BUILT_SRPM="${BUILT_SRPMS[0]}"

BUILT_EVR="$(rpm -qp --qf '%{name}-%{version}-%{release}\n' "${BUILT_SRPM}")"
if [[ "${BUILT_EVR}" != *".erofz"* ]]; then
  echo "error: expected .erofz in built SRPM release, got: ${BUILT_EVR}" >&2
  exit 1
fi

DEST_SRPM="${OUT_DIR}/$(basename "${BUILT_SRPM}")"
cp -f "${BUILT_SRPM}" "${DEST_SRPM}"
echo "==> Built patched SRPM: ${DEST_SRPM} (${BUILT_EVR})"
