# Public certificates

Inventory:

| File | Checked by | Signs | Build option |
|---|---|---|---|
| `rauc-keyring.pem` | RAUC on the device | RAUC bundles (CA: signing cert must chain to it) | `BR2_PACKAGE_DBL_RAUC_KEYRING` |
| `sysext.crt` | kernel trusted keyring | app image verity root hashes | `BR2_PACKAGE_DBL_VERITY_SIG_CERTS` |

Each file may hold more than one certificate (a backup next to the primary).

NB: The current files are placeholders (CN `syncro-placeholder-*`), to be replaced by Dedband Inc. HSM-held keys.
