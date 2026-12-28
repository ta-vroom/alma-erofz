#!/usr/bin/env bash
set -euo pipefail

# Query kernel.org releases.json for the newest active Linux LTS release
# (or the latest release in an optional --series <major.minor>), or format
# the tarball URL for an explicit --version override.
# Outputs:
#   version=<version>
#   source_url=<url>

SERIES=""
EXACT_VERSION=""

usage() {
  cat <<'EOF'
Usage: check-upstream-lts.sh [--series <major.minor>] [--version <exact-version>]

Options:
  --series <major.minor>     Optional LTS series filter on kernel.org (defaults to newest active LTS).
  --version <exact-version>  Explicit kernel version override (e.g. 7.3.1).
  -h, --help                 Show this help message.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --series)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "error: --series requires a value" >&2
        exit 1
      fi
      SERIES="$2"
      shift 2
      ;;
    --version)
      if [[ $# -lt 2 ]]; then
        echo "error: --version requires a value" >&2
        exit 1
      fi
      EXACT_VERSION="$2"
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

if [[ -n "${EXACT_VERSION}" ]]; then
  if [[ ! "${EXACT_VERSION}" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "error: invalid --version format: '${EXACT_VERSION}' (expected X.Y or X.Y.Z)" >&2
    exit 1
  fi
  major="${EXACT_VERSION%%.*}"
  source_url="https://cdn.kernel.org/pub/linux/kernel/v${major}.x/linux-${EXACT_VERSION}.tar.xz"
  printf 'version=%s\n' "${EXACT_VERSION}"
  printf 'source_url=%s\n' "${source_url}"
  exit 0
fi

if [[ -n "${SERIES}" && ! "${SERIES}" =~ ^[0-9]+\.[0-9]+$ ]]; then
  echo "error: invalid --series format: '${SERIES}' (expected X.Y)" >&2
  exit 1
fi

python3 - "${SERIES}" <<'PY'
import json
import re
import sys
import urllib.request

series = sys.argv[1]
url = "https://www.kernel.org/releases.json"
ver_re = re.compile(r"^([0-9]+)\.([0-9]+)(?:\.([0-9]+))?$")
series_re = re.compile(rf"^{re.escape(series)}(\.[0-9]+)?$") if series else None

def version_key(version: str):
    m = ver_re.match(version)
    if not m:
        return (0, 0, 0)
    return (int(m.group(1)), int(m.group(2)), int(m.group(3) or 0))

req = urllib.request.Request(url, headers={"User-Agent": "alma-erofz/1.0"})
with urllib.request.urlopen(req, timeout=30) as resp:
    data = json.load(resp)

releases = [
    r for r in data.get("releases", [])
    if isinstance(r.get("version"), str)
    and ver_re.match(r["version"])
    and r.get("source")
    and not r.get("iseol")
]

if series_re:
    matches = [r for r in releases if series_re.match(r["version"])]
    longterm = [r for r in matches if r.get("moniker") == "longterm"]
    candidates = longterm or matches
    target_desc = f"series '{series}'"
else:
    candidates = [r for r in releases if r.get("moniker") == "longterm"]
    target_desc = "active longterm"

if not candidates:
    print(f"error: no kernel.org release found for {target_desc}", file=sys.stderr)
    sys.exit(1)

chosen = max(candidates, key=lambda r: version_key(r["version"]))

print(f"version={chosen['version']}")
print(f"source_url={chosen['source']}")
PY
