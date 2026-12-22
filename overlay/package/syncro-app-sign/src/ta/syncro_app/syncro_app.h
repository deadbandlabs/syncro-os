/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Copyright 2026 Deadband Inc. */
/*
 * syncro_app TA: per-unit app signing key, label "syncro-app-v1", P-384,
 * derived from unit HUK on every use, never stored
 *
 * Shared by the TA and syncro-app-sign (client)
 */
#ifndef SYNCRO_APP_H
#define SYNCRO_APP_H

#define SYNCRO_APP_UUID \
 { 0x3c8f1d52, 0x9b0e, 0x4a7d, \
 { 0x8e, 0x61, 0x2f, 0xd4, 0x57, 0xa0, 0x1b, 0xc9 } }

/*
 * Unit certificate, DER, fixed bytes for this unit
 * [out] memref[0]: certificate (SYNCRO_APP_CERT_MAX)
 */
#define SYNCRO_APP_CMD_CERT 0

/*
 * Verity root hash signature: PKCS#7 signedData, detached, no signed
 * attributes, over the lowercase hex root hash (systemd-repart format)
 * Waits for a new SW3 press first (SYNCRO_APP_PRESS_MS)
 * TEE_ERROR_CANCEL if cancelled
 * [in]  memref[0]: root hash, 32 bytes (SHA-256 verity)
 * [out] memref[1]: PKCS#7 DER (SYNCRO_APP_P7_MAX)
 */
#define SYNCRO_APP_CMD_SIGN_VERITY 1

/*
 * User approval only: waits for a new SW3 press (SYNCRO_APP_PRESS_MS)
 * TEE_SUCCESS = pressed, TEE_ERROR_CANCEL = cancelled. No parameters, unit key not used
 */
#define SYNCRO_APP_CMD_PRESS 2

#define SYNCRO_APP_ROOT_HASH_LEN 32
#define SYNCRO_APP_CERT_MAX 1024
#define SYNCRO_APP_P7_MAX 2048
#define SYNCRO_APP_PRESS_MS 30000
/* TEE_ERROR_TIMEOUT, not in the client API headers */
#define SYNCRO_APP_ERROR_TIMEOUT 0xFFFF3001

#endif /* SYNCRO_APP_H */
