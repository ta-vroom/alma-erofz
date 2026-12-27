# alma-erofz

Automated AlmaLinux 10 kernel SRPM builder with `CONFIG_EROFS_FS_ZIP_ZSTD=y` enabled, submitted to Fedora Copr via GitHub Actions.

## Build Flow

1. **Check upstream (`scripts/check-upstream.sh`):** Runs daily (06:00 UTC) or on `workflow_dispatch` inside an `almalinux:10` container to query `baseos-source` for the latest `kernel` EVR (`%{version}-%{release}`). If a GitHub Release `kernel-<evr>` already exists (and `force` is not set), the workflow exits early.
2. **Build patched SRPM (`scripts/build-srpm.sh`):** Downloads the AlmaLinux 10 kernel SRPM, unpacks it, enables `CONFIG_EROFS_FS_ZIP_ZSTD=y` (and ensures `CONFIG_EROFS_FS_ZIP=y`) in `SOURCES/kernel-x86_64-rhel.config` and `SOURCES/kernel-local`, patches `SPECS/kernel.spec` with `%define buildid .erofz` and slim build flags (`baseonly=1`, `debug=0`, `debuginfo=0`, `doc=0`, `kabichk=0`, `cross_headers=0`, `zfcpdump=0`), and repacks the `.src.rpm`.
3. **Submit to Copr & publish Release (`.github/workflows/build-kernel.yml`):** Uploads the `.src.rpm` as a workflow artifact, submits it to Copr with `copr-cli build`, and creates (or updates on `force` rebuild) the `kernel-<evr>` GitHub Release with the patched SRPM attached.

## One-Time Setup

### 1. Create a Copr project

Create a Copr project (default name: `alma-erofz`) targeting your desired AlmaLinux 10 / EL10 chroots (for example `alma+epel-10-x86_64` or `rhel+epel-10-x86_64`).

### 2. Configure GitHub Secrets and Variables

In your repository settings (**Settings → Secrets and variables → Actions**):

- **Secret `COPR_CONFIG`** *(required)*: Full contents of your `~/.config/copr` API token block from https://copr.fedorainfracloud.org/api/.
- **Variable `COPR_PROJECT`** *(optional)*: Copr project name (or `owner/project`). Defaults to `alma-erofz`.
- **Variable `COPR_CHROOTS`** *(optional)*: Space- or comma-separated list of chroots to pass as `-r <chroot>` to `copr-cli build`. When omitted, Copr builds all enabled chroots for the project.

## Manual Workflow Dispatch Options

Under **Actions → Build AlmaLinux 10 EROFS-ZSTD Kernel → Run workflow**:

- **`force`** (default `false`): Rebuild even if the `kernel-<evr>` GitHub Release already exists.
- **`skip_copr`** (default `false`): Build the patched SRPM and upload it as a workflow artifact, skipping Copr submission and GitHub Release creation (useful for dry runs).
- **`wait_for_copr`** (default `false`): Wait for the Copr build to finish before creating the GitHub Release. When `false`, `copr-cli build --nowait` is used.

## Local Testing

Using `podman` (or replace `podman` with `docker`):

```bash
# Check latest upstream AlmaLinux 10 kernel EVR
EVR="$(podman run --rm -v "${PWD}:/work:Z" -w /work almalinux:10 ./scripts/check-upstream.sh)"
echo "${EVR}"

# Build the patched SRPM into ./out
podman run --rm -v "${PWD}:/work:Z" -w /work almalinux:10 \
  ./scripts/build-srpm.sh --evr "${EVR}" --out-dir /work/out
```

## Installing on AlmaLinux 10

Once Copr finishes building, enable your Copr repository and update/install the kernel:

```bash
sudo dnf copr enable <copr-owner>/alma-erofz
sudo dnf upgrade kernel
```

Verify EROFS ZSTD support after rebooting into the `.erofz` kernel:

```bash
uname -r
grep CONFIG_EROFS_FS_ZIP_ZSTD "/boot/config-$(uname -r)"
```
