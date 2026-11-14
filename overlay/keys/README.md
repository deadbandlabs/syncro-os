# Public certificates

DBL release keys, managed by dbl-keytools.
Self-signed by `O=Deadband Inc.`, valid 100 years.

| File | Key | Signs |
|---|---|---|
| `dbl-release.crt` | HSM slot 01 | FITs, RAUC bundles, app image (sysext) verity root hashes |
| `dbl-release-backup.crt` | HSM slot 02 | (unused) |
| `release-certs.pem` | concatenated from both the above | |
| `debug-certs.pem` | `release-certs.pem` + the dbl-buildroot insecure test cert | debug builds only |
| `dbl-tbb-stock.pub.pem` | HSM slot 03 | TF-A TBB certificates of `fip.bin` |
| `dbl-tbb-consent.pub.pem` | HSM slot 04 | TF-A TBB certificates of `fip-consent.bin`, `fip-programmer.bin` |

Where each is checked:

| Checked by | File | Build option |
|---|---|---|
| U-Boot (FIT signature, `required-mode any`) | `dbl-release.crt`, `dbl-release-backup.crt` | `BR2_PACKAGE_DBL_FIT_PUBKEYS` |
| RAUC on the device (`/etc/rauc/keyring.pem`) | `release-certs.pem` | `BR2_PACKAGE_DBL_RAUC_KEYRING` |
| kernel trusted keyring (dm-verity root hash) | `release-certs.pem` | `BR2_PACKAGE_DBL_VERITY_SIG_CERTS` |

The FIT key name is the file name without `.crt`. It must equal the HSM key label.

Release builds sign the rootfs FIT and the FIPs with the dbl-buildroot test
keys. They do not boot until re-signed with the DBL keys by
`../../tools/sign-release.sh`, which also builds the RAUC bundles. It refuses
to sign unless the HSM keys match the files here.

Debug builds (`../syncro-os-debug.fragment`) also trust the test key for FITs,
RAUC bundles and app images. Debug/CI needs no HSM. A closed unit only runs a
TBB-signed release FIP, so this is safe.

`debug-certs.pem` holds a copy of the test cert. Regenerate it if dbl-buildroot changes that key:

```
cat release-certs.pem ../../modules/dbl-buildroot/board/myd-yf135/insecure-test-key/insecure-test-key.crt > debug-certs.pem
```

Fingerprints (SHA-256, DER):

- `dbl-release`: `E1:8E:02:70:E5:92:C2:D5:A9:26:97:C6:05:BA:80:22:5E:77:F2:0E:79:90:81:84:D3:38:8F:A9:F3:A8:68:C9`
- `dbl-release-backup`: `62:D8:7D:C7:75:51:2B:9F:97:1A:7E:8C:38:83:21:45:42:68:E7:4C:67:B0:59:AD:0B:C1:F7:6A:8F:DF:77:F0`
