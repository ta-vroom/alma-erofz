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
