# Deadband Labs Syncro OS

System image for Deadband Labs Syncro. Built with Buildroot on top of the [dbl-buildroot](https://github.com/deadbandlabs/dbl-buildroot) SDK, a shared board layer for the STM32MP135 MYIR MYC-YF135 system-on-module.

## Overview

Syncro OS implements:

- Integration of Deadband Labs' Verified Boot for release images.
- Signed systemd-sysext apps, replaceable at runtime as an RAUC artifact repo.
- Device management over USB gadget HID via `xferd`.
- Dev mode to enable a persistent `/etc` overlay, writable and executable `/opt`, ssh, serial console, and USB networking.
- Device tree for USB Mux control, DMA-driven status/accent LEDs, and GPIO. See [syncro-mainboard](https://github.com/deadbandlabs/syncro-mainboard).

## Repository layout

```text
modules/dbl-buildroot/   shared board layer
overlay/                 project Buildroot external tree
tools/                   image signing helpers
```

The board layer and third-party driver trees are git submodules. Clone with `--recurse-submodules`, or run `git submodule update --init --recursive` after cloning.

## Build

Prerequisites: Nix with flakes and the `fetch-closure` experimental feature, to pull the prebuilt app overlays from the binary cache. For bare `nix build`, add `extra-experimental-features = fetch-closure` to `nix.conf` or set it in `NIX_CONFIG`. `direnv allow` enters the development shell automatically.

```bash
make                       # release image
make debug                 # debug image
nix build                  # hermetic release image -> result/images/
nix build .#debug          # hermetic debug image
```

Release images must be re-signed before flashing.

Versions are set in `overlay/rootfs-overlay/usr/lib/os-release`:

- `VERSION_ID`: update per release and tag the commit `v<VERSION_ID>`. Rootfs bundles must have the same version. Downgrades are refused without approval.
- `SYSEXT_LEVEL`: update when the app ABI changes. Apps must match `ID` and `SYSEXT_LEVEL`.
- `BUILD_ID`: commit, added by the build (`-dirty` with uncommitted changes).

## Apps

Device-side software (cogbox, tierod) is installed as an app on top of the OS image, as a signed sysext image delivered via RAUC. Only one app is active at a time, replaced on installation. The OS ships `xferd` for device management and a built-in app as a backup/default. Packaging lives in syncro-apps.

Apps are installed over USB through `xferd`. If an installed app is missing, unsigned, or tampered, the OS runs the built-in app instead.

## Keys

This repo contains public certificates only. For key usage, where each is checked, the release and test-key signing flow, and fingerprints: see [overlay/keys/README.md](overlay/keys/README.md).

## CI

GitHub Actions runs on pushes and pull requests to `main` and `release/*`: pin check, lockfile check, pre-commit hooks, release build, and debug build.

## Security

Report vulnerabilities privately; see [SECURITY.md](SECURITY.md).

## License

GPL-2.0-or-later for the project, with some files under other licenses as marked by SPDX headers and `REUSE.toml`. Third-party sources keep their own licenses. See [LICENSE](LICENSE) and `LICENSES/`.
