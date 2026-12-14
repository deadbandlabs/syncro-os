# Public certificates

DBL release keys, managed by dbl-keytools.
Self-signed by `O=Deadband Inc.`, valid 100 years.

| File | Key | Signs |
|---|---|---|
| `dbl-release.crt` | HSM slot 01 | FITs, RAUC bundles, app image (sysext) verity root hashes |
| `dbl-release-backup.crt` | HSM slot 02 | (unused) |
| `release-certs.pem` | concatenated from both the above | |
| `debug-certs.pem` | `release-certs.pem` + the dbl-buildroot insecure test cert | debug builds only |
| `dbl-manifest.crt` | HSM slot 03 (RSA-3072) | release manifests (image hashes), checked by the unitkey TA before it signs TF-A certificates with per-unit keys |
| `dbl-deviceid-ca.crt` | HSM slot 05 (P-384) | per-unit DeviceID certs (SHA-384) |

TF-A TBB keys are per unit (slot keys, W_s / W_c, derived in the unitkey TA). No fleet-wide TBB key is used.

Where each is checked:

| Checked by | File | Build option |
|---|---|---|
| U-Boot (FIT signature, `required-mode any`) | `dbl-release.crt`, `dbl-release-backup.crt` | `BR2_PACKAGE_DBL_FIT_PUBKEYS` |
| RAUC on the device (`/etc/rauc/keyring.pem`) | `release-certs.pem` | `BR2_PACKAGE_DBL_RAUC_KEYRING` |
| kernel trusted keyring (dm-verity root hash) | `release-certs.pem` | `BR2_PACKAGE_DBL_VERITY_SIG_CERTS` |
| unitkey TA (manifest signature) | `dbl-manifest.crt` | `BR2_PACKAGE_DBL_MANIFEST_PUBKEYS` |
| station / host tools (DeviceID cert chain) | `dbl-deviceid-ca.crt` | (not built in) |

The FIT key name is the file name without `.crt`. It must equal the HSM key label.

Release builds sign the rootfs FIT and the FIP certificates with the
dbl-buildroot test keys. `../../tools/sign-release.sh` re-signs the FIT and
signs the release manifest with the DBL keys, and builds the RAUC bundles. It
refuses to sign unless the HSM keys match the files here. Each unit's TA
re-signs the FIP certificates for that manifest (`dbl-provision`).

Debug builds (`../syncro-os-debug.fragment`) also trust the test key for FITs,
RAUC bundles, app images and manifests. Debug/CI needs no HSM. A closed unit
only boots FIP certificates its own TA signed, and a release TA signs only for
`dbl-manifest` manifests, which `sign-release.sh` never makes for debug builds.

For local releas tests on open units, use syncro-os-testkey.fragment by running:

```
make release TESTKEY=1
make linux-reconfigure optee-os-rebuild uboot-rebuild arm-trusted-firmware-rebuild all
```

`debug-certs.pem` holds a copy of the test cert. Regenerate it if dbl-buildroot changes that key:

```
cat release-certs.pem ../../modules/dbl-buildroot/board/myc-yf135/insecure-test-key/insecure-test-key.crt > debug-certs.pem
```

Fingerprints (SHA-256, DER):

Key set provisioned 2026-12-09, DKEK KCV `d2109411e5a0f87a`.

- `dbl-release`: `24:8F:B4:38:07:3C:8C:BC:90:59:23:14:CA:64:88:70:91:75:55:C7:59:01:75:3C:46:8D:8F:2F:45:47:27:B1`
- `dbl-release-backup`: `B7:FC:92:93:89:C6:CC:FF:36:93:84:A8:16:31:9D:12:02:48:0C:EA:1C:AA:25:A2:0D:D1:74:C0:3F:96:F1:A7`
- `dbl-manifest`: `47:AC:84:4B:6E:DC:24:2E:EF:A3:1E:A5:2B:27:92:F4:54:72:FA:ED:E6:B6:E4:EC:FF:40:79:12:F4:80:07:12`
- `dbl-deviceid-ca`: `E4:06:F8:F0:C8:58:8E:57:12:13:9D:B6:C2:65:41:CB:94:95:21:E2:D0:B2:89:09:B9:3F:EE:F2:69:32:27:E0`
