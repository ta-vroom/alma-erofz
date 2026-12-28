#!/usr/bin/env bash
set -euo pipefail

# Build a patched Linux LTS SRPM using AlmaLinux 10's x86_64_v2 kernel config,
# CONFIG_EROFS_FS_ZIP_ZSTD=y, and HOSTCFLAGS="-march=x86-64-v2" so Copr's EL10
# chroot produces RPMs whose kernel and host tools stay x86_64_v2-compatible.
# Intended to run inside docker.io/almalinux/10-base:latest (--platform=linux/amd64/v2).

VERSION=""
URL=""
OUT_DIR="./out"

usage() {
  cat <<'EOF'
Usage: build-lts-srpm.sh --version <version> --url <tarball-url> [--out-dir <dir>]

Options:
  --version <version>  Upstream kernel version (e.g. 7.3.2).
  --url <tarball-url>  URL to the upstream linux-<version>.tar.xz tarball.
  --out-dir <dir>      Directory to write the patched .src.rpm (default: ./out).
  -h, --help           Show this help message.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "error: --version requires a value" >&2
        exit 1
      fi
      VERSION="$2"
      shift 2
      ;;
    --url)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "error: --url requires a value" >&2
        exit 1
      fi
      URL="$2"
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

if [[ -z "${VERSION}" || -z "${URL}" ]]; then
  echo "error: --version and --url are required" >&2
  usage >&2
  exit 1
fi

echo "==> Installing minimal SRPM build tools..."
dnf -y install --enablerepo=crb --setopt=install_weak_deps=False \
  gcc make bc bison flex dnf-plugins-core rpm-build cpio tar xz curl gawk hostname gzip diffutils findutils git-core

WORKDIR="$(mktemp -d)"
cleanup() {
  rm -rf "${WORKDIR}" || true
}
trap cleanup EXIT

mkdir -p \
  "${WORKDIR}/seed" \
  "${WORKDIR}/seed_extract" \
  "${WORKDIR}/src" \
  "${OUT_DIR}"

echo "==> Downloading AlmaLinux 10 x86_64_v2 kernel-core for base config..."
dnf -y download --destdir "${WORKDIR}/seed" kernel-core

mapfile -t SEED_RPMS < <(find "${WORKDIR}/seed" -maxdepth 1 -name 'kernel-core-*.rpm' | sort)
if [[ "${#SEED_RPMS[@]}" -ne 1 ]]; then
  echo "error: expected 1 kernel-core RPM, found ${#SEED_RPMS[@]}" >&2
  exit 1
fi

(
  cd "${WORKDIR}/seed_extract"
  rpm2cpio "${SEED_RPMS[0]}" | cpio -id --quiet './lib/modules/*/config'
)

mapfile -t SEED_CONFIGS < <(find "${WORKDIR}/seed_extract" -path '*/lib/modules/*/config' -type f | sort)
if [[ "${#SEED_CONFIGS[@]}" -ne 1 ]]; then
  echo "error: expected 1 extracted kernel config, found ${#SEED_CONFIGS[@]}" >&2
  exit 1
fi
SEED_CONFIG="${SEED_CONFIGS[0]}"
echo "==> Extracted seed config from $(basename "${SEED_RPMS[0]}")"

echo "==> Downloading and extracting Linux ${VERSION} from ${URL}..."
curl -fsSL "${URL}" | tar -xJ -C "${WORKDIR}/src"

mapfile -t SRC_DIRS < <(find "${WORKDIR}/src" -mindepth 1 -maxdepth 1 -type d | sort)
if [[ "${#SRC_DIRS[@]}" -ne 1 ]]; then
  echo "error: expected 1 extracted source directory, found ${#SRC_DIRS[@]}" >&2
  exit 1
fi
SRC_DIR="${SRC_DIRS[0]}"

echo "==> Configuring Linux ${VERSION}..."
pushd "${SRC_DIR}" >/dev/null
git init -q
git config gc.auto 0
git config maintenance.auto false
git config user.name "alma-erofz"
git config user.email "alma-erofz@localhost"
git add -A
git commit -q -m "Import Linux ${VERSION}"
cp -f "${SEED_CONFIG}" .config

./scripts/config \
  --set-str LOCALVERSION "-erofz" \
  --disable LOCALVERSION_AUTO \
  --set-str SYSTEM_TRUSTED_KEYS "" \
  --set-str SYSTEM_REVOCATION_KEYS "" \
  --enable EROFS_FS_ZIP \
  --enable EROFS_FS_ZIP_ZSTD \
  --disable DEBUG_INFO \
  --disable DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT \
  --disable DEBUG_INFO_DWARF4 \
  --disable DEBUG_INFO_DWARF5 \
  --disable DEBUG_INFO_BTF \
  --enable DEBUG_INFO_NONE

make olddefconfig

grep -qx 'CONFIG_EROFS_FS_ZIP_ZSTD=y' .config || {
  echo "error: CONFIG_EROFS_FS_ZIP_ZSTD=y missing in .config after olddefconfig" >&2
  exit 1
}
grep -qx 'CONFIG_EROFS_FS_ZIP=y' .config || {
  echo "error: CONFIG_EROFS_FS_ZIP=y missing in .config after olddefconfig" >&2
  exit 1
}

echo "==> Generating initial SRPM via make srcrpm-pkg..."
make srcrpm-pkg
popd >/dev/null

mapfile -t GEN_SRPMS < <(find "${SRC_DIR}/rpmbuild/SRPMS" -maxdepth 1 -name '*.src.rpm' 2>/dev/null | sort)
if [[ "${#GEN_SRPMS[@]}" -eq 0 && -d "${HOME}/rpmbuild/SRPMS" ]]; then
  mapfile -t GEN_SRPMS < <(find "${HOME}/rpmbuild/SRPMS" -maxdepth 1 -name '*.src.rpm' | sort)
fi
if [[ "${#GEN_SRPMS[@]}" -ne 1 ]]; then
  echo "error: expected 1 generated SRPM from srcrpm-pkg, found ${#GEN_SRPMS[@]}" >&2
  exit 1
fi
GEN_SRPM="${GEN_SRPMS[0]}"
echo "==> Generated: $(basename "${GEN_SRPM}")"

TOPDIR="${WORKDIR}/repack"
mkdir -p \
  "${TOPDIR}/BUILD" \
  "${TOPDIR}/RPMS" \
  "${TOPDIR}/SOURCES" \
  "${TOPDIR}/SPECS" \
  "${TOPDIR}/SRPMS"

echo "==> Unpacking generated SRPM into ${TOPDIR}..."
rpm --define "_topdir ${TOPDIR}" -ivh "${GEN_SRPM}"

SPEC="${TOPDIR}/SPECS/kernel.spec"
if [[ ! -f "${SPEC}" ]]; then
  echo "error: expected spec file not found: ${SPEC}" >&2
  exit 1
fi

echo "==> Patching SPECS/kernel.spec for Copr EL10 BuildRequires and x86-64-v2 host tools..."
PATCHED_SPEC="${TOPDIR}/SPECS/kernel.spec.patched"
awk '
  {
    print
    if (!added_br && $0 ~ /^Name:[[:space:]]/) {
      print "BuildRequires: gcc make bc bison flex elfutils-libelf-devel openssl-devel openssl perl rsync kmod diffutils findutils cpio tar xz zstd hostname gawk python3"
      added_br = 1
    }
    if (!added_build && $0 ~ /^%build[[:space:]]*$/) {
      print "export HOSTCFLAGS=\"-march=x86-64-v2\""
      print "export HOSTCXXFLAGS=\"-march=x86-64-v2\""
      print "export KBUILD_HOSTCFLAGS=\"-march=x86-64-v2\""
      print "export KBUILD_BUILD_USER=\"alma-erofz\""
      print "export KBUILD_BUILD_HOST=\"copr\""
      added_build = 1
    }
  }
  END {
    if (!added_br) {
      print "error: could not find Name: line in kernel.spec" > "/dev/stderr"
      exit 1
    }
    if (!added_build) {
      print "error: could not find %build line in kernel.spec" > "/dev/stderr"
      exit 1
    }
  }
' "${SPEC}" > "${PATCHED_SPEC}"
mv -f "${PATCHED_SPEC}" "${SPEC}"

echo "==> Patched kernel.spec summary:"
grep -nE '^BuildRequires: gcc make bc|^%build[[:space:]]*$|^export (HOSTCFLAGS|HOSTCXXFLAGS|KBUILD_HOSTCFLAGS|KBUILD_BUILD_USER|KBUILD_BUILD_HOST)=' "${SPEC}"

echo "==> Repacking patched SRPM..."
rpmbuild --define "_topdir ${TOPDIR}" -bs "${SPEC}"

mapfile -t BUILT_SRPMS < <(find "${TOPDIR}/SRPMS" -maxdepth 1 -name '*.src.rpm' | sort)
if [[ "${#BUILT_SRPMS[@]}" -ne 1 ]]; then
  echo "error: expected 1 repacked SRPM, found ${#BUILT_SRPMS[@]}" >&2
  exit 1
fi
BUILT_SRPM="${BUILT_SRPMS[0]}"

BUILT_EVR="$(rpm -qp --qf '%{name}-%{version}-%{release}\n' "${BUILT_SRPM}")"
if [[ "${BUILT_EVR}" != *"erofz"* ]]; then
  echo "error: expected 'erofz' in built SRPM NEVR, got: ${BUILT_EVR}" >&2
  exit 1
fi

DEST_SRPM="${OUT_DIR}/$(basename "${BUILT_SRPM}")"
cp -f "${BUILT_SRPM}" "${DEST_SRPM}"
echo "==> Built patched LTS SRPM: ${DEST_SRPM} (${BUILT_EVR})"
