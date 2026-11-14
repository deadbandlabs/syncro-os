# Apps using signed sysext images via RAUC

The device-side software (cogbox, tierod) is installed as an app on top of the OS image.
One app is installed at a time; installing another replaces it. The OS ships a built-in
`cogboxd`/`xferd` that runs whenever no app is merged.

## Package format

An app is a RAUC bundle with one artifact image:

```
manifest.raucm
  [update]  compatible=myd-yf135  version=<app version>
  [bundle]  format=verity
  [image.apps/app]  filename=app.raw
app.raw     signed verity disk image (systemd DDI)
```

`app.raw` is a GPT image made with `systemd-repart` from the app tree:

| Partition | Content |
|---|---|
| `root` | squashfs of `usr/`, **xz** compression (the kernel has no gzip squashfs; repart's default) |
| `root-verity` | dm-verity hash tree |
| `root-verity-sig` | PKCS#7 signature of the root hash |

The tree contains only `/usr`:

- `usr/bin/...` app binaries (libc-only)
- `usr/lib/extension-release.d/extension-release.app` with `ID=syncro-os` and
  `SYSEXT_LEVEL` equal to the OS's (`rootfs-overlay/usr/lib/os-release`). A different
  level is skipped and the built-in app runs.
- units under `usr/lib/systemd/system/`; no `/etc`, no new `[Install]` enablement

Signed by two keys

1. The bundle with a key in `keys/release-certs.pem` (RAUC keyring)
1. The root hash with a key in `keys/release-certs.pem` (kernel trusted keyring)

See `keys/README.md`.

Packaging lives in syncro-cogbox.

## Install

`rauc install app.raucb`, over USB or ssh.

RAUC then:

1. Checks the bundle signature and refuses plain bundles
1. Copies `app.raw` to `/mnt/overlay/apps/.artifact-app-<sha256>` and flips the
   `/mnt/overlay/apps/app` symlink (artifact repo, `rauc-system.conf`)
1. Runs `/usr/lib/syncro/app-post-install`, which restarts `systemd-sysext.service`;
   app units restart with it (`PartOf=systemd-sysext.service`)

At boot, `systemd-sysext` merges `/etc/extensions/app.raw -> /mnt/overlay/apps/app` into
`/usr`. The kernel checks the root hash signature (drop-in in
`rootfs-overlay/usr/lib/systemd/system/systemd-sysext.service.d/`). If the image is
missing, unsigned, tampered or for another `SYSEXT_LEVEL`, nothing is merged and the
built-in app runs.

Older app versions install freely (rollback allowed). OS bundles refuse a downgrade unless
`DBL_ALLOW_DOWNGRADE=1` is set; OS updates do not update the current app.

## Known issues and workarounds

| Issue | Workaround |
|---|---|
| RAUC artifact repos are a preview in RAUC 1.13 | Pin RAUC; re-check on bumps |
| RAUC opens every repo on every install; a missing repo dir fails OS installs too | tmpfiles `d /mnt/overlay/apps` |
| RAUC leaves `app.tmp-link` after a power cut during the symlink flip; later app installs fail with "File exists" (also in RAUC master) | tmpfiles removes `*.tmp-link` at boot |
| RAUC passes `RAUC_MF_VERSION` to bundle hooks only, not to system handlers | the downgrade guard reads `manifest.raucm` |
| systemd 256 asks for an image passphrase forever when the kernel rejects the signature (stalls boot) | `SetCredential=dissect.passphrase:none` in the sysext drop-in |
| systemd reuses an existing verity device with the same root hash, so a reinstalled artifact keeps a damaged mapping | `SYSTEMD_VERITY_SHARING=0` in the sysext drop-in |
| With userspace verity on, certs in `/etc/verity.d` or `/run/verity.d` are trusted | `SYSTEMD_ALLOW_USERSPACE_VERITY=0`; always refresh via `systemctl`, never `systemd-sysext` directly |
| `systemd-repart` writes gzip squashfs by default | force `-comp xz` in packaging |
