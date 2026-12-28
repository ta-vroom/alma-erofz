[![Copr build status](https://copr.fedorainfracloud.org/coprs/ta-vroom/alma-erofz/package/kernel/status_image/last_build.png)](https://copr.fedorainfracloud.org/coprs/ta-vroom/alma-erofz/package/kernel/)

# alma-erofz

Automated AlmaLinux 10 kernel SRPM builder with `CONFIG_EROFS_FS_ZIP_ZSTD=y` enabled, submitted to Fedora Copr via GitHub Actions.

## Installing

```bash
sudo dnf copr enable <copr-owner>/alma-erofz
sudo dnf upgrade kernel
```

Verify EROFS ZSTD support after rebooting into the `.erofz` kernel:

```bash
uname -r
grep CONFIG_EROFS_FS_ZIP_ZSTD "/boot/config-$(uname -r)"
```

## Linux 7.3 LTS Kernel (`alma-erofz-lts`)

[`.github/workflows/build-kernel-lts.yml`](.github/workflows/build-kernel-lts.yml) builds an SRPM from the latest upstream Linux 7.3 LTS release on kernel.org seeded with AlmaLinux 10's `x86_64_v2` kernel config, `CONFIG_EROFS_FS_ZIP_ZSTD=y`, and `HOSTCFLAGS="-march=x86-64-v2"` so Copr's EL10 chroot produces `x86_64_v2`-compatible kernels and host tools.

- **Copr project:** Create a separate Copr project (default: `alma-erofz-lts`). The workflow reuses the `COPR_CONFIG` Actions secret and reads optional variables `COPR_LTS_PROJECT` and `COPR_LTS_CHROOTS`.
- **Dry run:** Run the workflow manually with `skip_copr: true` to build and inspect the `.src.rpm` artifact without submitting to Copr or creating a release.
- **Install:**

```bash
sudo dnf copr enable <copr-owner>/alma-erofz-lts
sudo dnf upgrade kernel
```
