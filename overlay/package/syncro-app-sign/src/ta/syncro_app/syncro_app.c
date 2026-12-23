// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright 2026 Deadband Inc.
/*
 * syncro_app TA, see syncro_app.h
 *
 * Unit certificate: self-signed X.509 v3, CN=syncro-app
 * serial = SHA-256(public key)[0:16] (top bit cleared)
 * validity 20260101000000 - 99991231235959, ecdsa-with-SHA384
 * Signature value differs per call (random k); systemd finds the signer by issuer + serial
 * and checks only the key, so any copy works.
 */
#include <dbl_key.h>
#include <mbedtls/asn1write.h>
#include <mbedtls/ecdsa.h>
#include <mbedtls/oid.h>
#include <mbedtls/pk.h>
#include <mbedtls/sha256.h>
#include <mbedtls/sha512.h>
#include <mbedtls/x509_crt.h>
#include <pta_user_indicator.h>
#include <pta_user_presence.h>
#include <string.h>
#include <syncro_app.h>
#include <tee_internal_api.h>

#define LABEL "syncro-app-v1"
#define CN "CN=syncro-app"
#define POLL_MS 50
#define SERIAL_LEN 16
#define P384_LEN 48
#define ECDSA_SIG_MAX MBEDTLS_ECDSA_MAX_SIG_LEN(384)

static TEE_Result load_key(mbedtls_pk_context *pk)
{
	TEE_Result res = TEE_ERROR_GENERIC;
	int ret = mbedtls_pk_setup(pk,
				   mbedtls_pk_info_from_type(MBEDTLS_PK_ECKEY));

	if (ret) {
		EMSG("pk_setup: -%#x", -ret);
		return TEE_ERROR_GENERIC;
	}
	res = dbl_key_load_curve(MBEDTLS_ECP_DP_SECP384R1,
				 (const uint8_t *)LABEL, strlen(LABEL),
				 mbedtls_pk_ec(*pk));
	if (res)
		EMSG("key load: %#"PRIx32, res);
	return res;
}

/* Unit certificate into out (*len in: size, out: length) */
static TEE_Result make_cert(mbedtls_pk_context *pk, uint8_t *out, size_t *len)
{
	mbedtls_x509write_cert crt;
	uint8_t pt[1 + 2 * P384_LEN] = { };
	uint8_t serial[32] = { };
	size_t pt_len = 0;
	TEE_Result res = TEE_ERROR_GENERIC;
	int ret = 0;
	int n = 0;

	mbedtls_x509write_crt_init(&crt);
	ret = mbedtls_ecp_write_public_key(mbedtls_pk_ec(*pk),
					   MBEDTLS_ECP_PF_UNCOMPRESSED,
					   &pt_len, pt, sizeof(pt));
	if (!ret)
		ret = mbedtls_sha256(pt, pt_len, serial, 0);
	if (ret) {
		EMSG("pubkey/serial: -%#x", -ret);
		goto out;
	}
	serial[0] &= 0x7f;
	mbedtls_x509write_crt_set_version(&crt, MBEDTLS_X509_CRT_VERSION_3);
	mbedtls_x509write_crt_set_md_alg(&crt, MBEDTLS_MD_SHA384);
	mbedtls_x509write_crt_set_subject_key(&crt, pk);
	mbedtls_x509write_crt_set_issuer_key(&crt, pk);
	ret = mbedtls_x509write_crt_set_subject_name(&crt, CN);
	if (!ret)
		ret = mbedtls_x509write_crt_set_issuer_name(&crt, CN);
	if (!ret)
		ret = mbedtls_x509write_crt_set_serial_raw(&crt, serial,
							   SERIAL_LEN);
	if (!ret)
		ret = mbedtls_x509write_crt_set_validity(&crt,
							 "20260101000000",
							 "99991231235959");
	if (ret) {
		EMSG("cert fields: -%#x", -ret);
		goto out;
	}
	/* Written at the end of out */
	n = mbedtls_x509write_crt_der(&crt, out, *len, dbl_key_rng, NULL);
	if (n <= 0) {
		EMSG("cert der: %d", n);
		goto out;
	}
	memmove(out, out + *len - n, n);
	*len = n;
	res = TEE_SUCCESS;
out:
	mbedtls_x509write_crt_free(&crt);
	return res;
}

/*
 * PKCS#7 signedData, detached, no signed attributes, cert included.
 * Structure:
 *
 *   ContentInfo (SEQUENCE)
 *     signedData OID
 *     [0] EXPLICIT SignedData (SEQUENCE)
 *       version 1
 *       digestAlgorithms: SET { sha384 }
 *       encapContentInfo: SEQUENCE { data OID }   (no content: detached)
 *       [0] IMPLICIT cert
 *       signerInfos: SET { SignerInfo (SEQUENCE)
 *         version 1
 *         issuerAndSerialNumber: SEQUENCE { issuer Name, serial INTEGER }
 *         digestAlgorithm: sha384
 *         signatureAlgorithm: ecdsa-with-SHA384
 *         signature: OCTET STRING } }
 *
 * Written from the end of buf (mbedtls_asn1_write_*), then memmove'd to front
 */
static int write_p7(uint8_t *buf, size_t size, const mbedtls_x509_crt *c,
			const uint8_t *sig, size_t sig_len)
{
	uint8_t *p = buf + size;
	size_t len = 0;
	size_t si = 0;
	size_t ias = 0;
	int ret = 0;

	/* SignerInfo */
	MBEDTLS_ASN1_CHK_ADD(si, mbedtls_asn1_write_octet_string(&p, buf, sig,
								 sig_len));
	MBEDTLS_ASN1_CHK_ADD(si, mbedtls_asn1_write_algorithm_identifier_ext(
		&p, buf, MBEDTLS_OID_ECDSA_SHA384,
		MBEDTLS_OID_SIZE(MBEDTLS_OID_ECDSA_SHA384), 0, 0));
	MBEDTLS_ASN1_CHK_ADD(si, mbedtls_asn1_write_algorithm_identifier(
		&p, buf, MBEDTLS_OID_DIGEST_ALG_SHA384,
		MBEDTLS_OID_SIZE(MBEDTLS_OID_DIGEST_ALG_SHA384), 0));
	MBEDTLS_ASN1_CHK_ADD(ias, mbedtls_asn1_write_raw_buffer(
		&p, buf, c->serial.p, c->serial.len));
	MBEDTLS_ASN1_CHK_ADD(ias, mbedtls_asn1_write_len(&p, buf,
							 c->serial.len));
	MBEDTLS_ASN1_CHK_ADD(ias, mbedtls_asn1_write_tag(&p, buf,
							 MBEDTLS_ASN1_INTEGER));
	MBEDTLS_ASN1_CHK_ADD(ias, mbedtls_asn1_write_raw_buffer(
		&p, buf, c->issuer_raw.p, c->issuer_raw.len));
	MBEDTLS_ASN1_CHK_ADD(ias, mbedtls_asn1_write_len(&p, buf, ias));
	MBEDTLS_ASN1_CHK_ADD(ias, mbedtls_asn1_write_tag(
		&p, buf, MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SEQUENCE));
	si += ias;
	MBEDTLS_ASN1_CHK_ADD(si, mbedtls_asn1_write_int(&p, buf, 1));
	MBEDTLS_ASN1_CHK_ADD(si, mbedtls_asn1_write_len(&p, buf, si));
	MBEDTLS_ASN1_CHK_ADD(si, mbedtls_asn1_write_tag(
		&p, buf, MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SEQUENCE));
	MBEDTLS_ASN1_CHK_ADD(si, mbedtls_asn1_write_len(&p, buf, si));
	MBEDTLS_ASN1_CHK_ADD(si, mbedtls_asn1_write_tag(
		&p, buf, MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SET));
	len += si;

	/* certificates [0] IMPLICIT */
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_raw_buffer(
		&p, buf, c->raw.p, c->raw.len));
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_len(&p, buf, c->raw.len));
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_tag(
		&p, buf, MBEDTLS_ASN1_CONTEXT_SPECIFIC |
			 MBEDTLS_ASN1_CONSTRUCTED | 0));

	/* contentInfo { data }, detached: no content */
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_oid(
		&p, buf, MBEDTLS_OID_PKCS7_DATA,
		MBEDTLS_OID_SIZE(MBEDTLS_OID_PKCS7_DATA)));
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_len(&p, buf,
		MBEDTLS_OID_SIZE(MBEDTLS_OID_PKCS7_DATA) + 2));
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_tag(
		&p, buf, MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SEQUENCE));

	/* digestAlgorithms */
	ret = mbedtls_asn1_write_algorithm_identifier(
		&p, buf, MBEDTLS_OID_DIGEST_ALG_SHA384,
		MBEDTLS_OID_SIZE(MBEDTLS_OID_DIGEST_ALG_SHA384), 0);
	if (ret < 0)
		return ret;
	len += ret;
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_len(&p, buf, ret));
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_tag(
		&p, buf, MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SET));

	/* SignedData */
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_int(&p, buf, 1));
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_len(&p, buf, len));
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_tag(
		&p, buf, MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SEQUENCE));
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_len(&p, buf, len));
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_tag(
		&p, buf, MBEDTLS_ASN1_CONTEXT_SPECIFIC |
			 MBEDTLS_ASN1_CONSTRUCTED | 0));

	/* ContentInfo */
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_oid(
		&p, buf, MBEDTLS_OID_PKCS7_SIGNED_DATA,
		MBEDTLS_OID_SIZE(MBEDTLS_OID_PKCS7_SIGNED_DATA)));
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_len(&p, buf, len));
	MBEDTLS_ASN1_CHK_ADD(len, mbedtls_asn1_write_tag(
		&p, buf, MBEDTLS_ASN1_CONSTRUCTED | MBEDTLS_ASN1_SEQUENCE));

	memmove(buf, p, len);
	return len;
}

/*
 * Waits for a new SW3 press, TEE_ERROR_TIMEOUT after SYNCRO_APP_PRESS_MS,
 * TEE_ERROR_CANCEL if the client cancels.
 * Requires user-presence and user-indicator PTAs. Closing sessions ends both.
 */
static TEE_Result wait_presence(void)
{
	const TEE_UUID uuid = PTA_USER_PRESENCE_UUID;
	const TEE_UUID ind_uuid = PTA_USER_INDICATOR_UUID;
	TEE_TASessionHandle s = TEE_HANDLE_NULL;
	TEE_TASessionHandle ind = TEE_HANDLE_NULL;
	TEE_Param p[TEE_NUM_PARAMS] = { };
	TEE_Result res = TEE_ERROR_GENERIC;
	uint32_t none = TEE_PARAM_TYPES(TEE_PARAM_TYPE_NONE,
					TEE_PARAM_TYPE_NONE,
					TEE_PARAM_TYPE_NONE,
					TEE_PARAM_TYPE_NONE);

	res = TEE_OpenTASession(&ind_uuid, TEE_TIMEOUT_INFINITE, 0, NULL,
				&ind, NULL);
	if (!res)
		res = TEE_InvokeTACommand(ind, TEE_TIMEOUT_INFINITE,
					  PTA_USER_INDICATOR_CMD_ACTIVATE, none,
					  p, NULL);
	if (!res)
		res = TEE_OpenTASession(&uuid, TEE_TIMEOUT_INFINITE, 0, NULL,
					&s, NULL);
	if (res) {
		TEE_CloseTASession(ind);
		return res;
	}
	p[0].value.a = SYNCRO_APP_PRESS_MS;
	res = TEE_InvokeTACommand(s, TEE_TIMEOUT_INFINITE,
				  PTA_USER_PRESENCE_CMD_ARM,
				  TEE_PARAM_TYPES(TEE_PARAM_TYPE_VALUE_INPUT,
						  TEE_PARAM_TYPE_NONE,
						  TEE_PARAM_TYPE_NONE,
						  TEE_PARAM_TYPE_NONE),
				  p, NULL);
	/* PTA ends the request on a press or timeout */
	TEE_UnmaskCancellation();
	while (!res) {
		res = TEE_InvokeTACommand(s, TEE_TIMEOUT_INFINITE,
					  PTA_USER_PRESENCE_CMD_POLL, none,
					  p, NULL);
		if (res != TEE_ERROR_NO_DATA)
			break;
		res = TEE_Wait(POLL_MS);
		if (res == TEE_ERROR_CANCEL)
			break;
		res = TEE_SUCCESS;
	}
	TEE_MaskCancellation();
	TEE_CloseTASession(s);
	TEE_CloseTASession(ind);
	return res;
}

static TEE_Result cmd_cert(uint32_t pt, TEE_Param params[TEE_NUM_PARAMS])
{
	mbedtls_pk_context pk;
	uint8_t der[SYNCRO_APP_CERT_MAX] = { };
	size_t len = sizeof(der);
	TEE_Result res = TEE_ERROR_GENERIC;

	if (pt != TEE_PARAM_TYPES(TEE_PARAM_TYPE_MEMREF_OUTPUT,
				  TEE_PARAM_TYPE_NONE,
				  TEE_PARAM_TYPE_NONE,
				  TEE_PARAM_TYPE_NONE))
		return TEE_ERROR_BAD_PARAMETERS;
	mbedtls_pk_init(&pk);
	res = load_key(&pk);
	if (!res)
		res = make_cert(&pk, der, &len);
	mbedtls_pk_free(&pk);
	if (res)
		return res;
	if (params[0].memref.size < len) {
		params[0].memref.size = len;
		return TEE_ERROR_SHORT_BUFFER;
	}
	memcpy(params[0].memref.buffer, der, len);
	params[0].memref.size = len;
	return TEE_SUCCESS;
}

static TEE_Result cmd_sign_verity(uint32_t pt,
				  TEE_Param params[TEE_NUM_PARAMS])
{
	static const char hex[] = "0123456789abcdef";
	mbedtls_pk_context pk;
	mbedtls_x509_crt c;
	uint8_t rh[SYNCRO_APP_ROOT_HASH_LEN] = { };
	char rh_hex[2 * SYNCRO_APP_ROOT_HASH_LEN] = { };
	uint8_t der[SYNCRO_APP_CERT_MAX] = { };
	uint8_t digest[P384_LEN] = { };
	uint8_t sig[ECDSA_SIG_MAX] = { };
	uint8_t p7[SYNCRO_APP_P7_MAX] = { };
	size_t der_len = sizeof(der);
	size_t sig_len = 0;
	TEE_Result res = TEE_ERROR_GENERIC;
	int n = 0;
	size_t i = 0;

	if (pt != TEE_PARAM_TYPES(TEE_PARAM_TYPE_MEMREF_INPUT,
				  TEE_PARAM_TYPE_MEMREF_OUTPUT,
				  TEE_PARAM_TYPE_NONE,
				  TEE_PARAM_TYPE_NONE) ||
		params[0].memref.size != sizeof(rh))
		return TEE_ERROR_BAD_PARAMETERS;
	/* Copy first, client can change shared memory at any time */
	memcpy(rh, params[0].memref.buffer, sizeof(rh));
	for (i = 0; i < sizeof(rh); i++) {
		rh_hex[2 * i] = hex[rh[i] >> 4];
		rh_hex[2 * i + 1] = hex[rh[i] & 0xf];
	}

	/* Load the key and build the certificate first: if either fails,
	 * the user shouldn't have to press the button for nothing. */
	mbedtls_pk_init(&pk);
	mbedtls_x509_crt_init(&c);
	res = load_key(&pk);
	if (!res)
		res = make_cert(&pk, der, &der_len);
	if (!res && mbedtls_x509_crt_parse_der(&c, der, der_len))
		res = TEE_ERROR_GENERIC;
	if (!res)
		res = wait_presence();
	if (res)
		goto out;
	res = TEE_ERROR_GENERIC;
	n = mbedtls_sha512((const uint8_t *)rh_hex, sizeof(rh_hex), digest, 1);
	if (!n)
		n = mbedtls_ecdsa_write_signature(mbedtls_pk_ec(pk),
						  MBEDTLS_MD_SHA384, digest,
						  sizeof(digest), sig,
						  sizeof(sig), &sig_len,
						  dbl_key_rng, NULL);
	if (n) {
		EMSG("sign: -%#x", -n);
		goto out;
	}
	n = write_p7(p7, sizeof(p7), &c, sig, sig_len);
	if (n <= 0) {
		EMSG("pkcs7: %d", n);
		goto out;
	}
	if (params[1].memref.size < (size_t)n) {
		params[1].memref.size = n;
		res = TEE_ERROR_SHORT_BUFFER;
		goto out;
	}
	memcpy(params[1].memref.buffer, p7, n);
	params[1].memref.size = n;
	res = TEE_SUCCESS;
out:
	mbedtls_x509_crt_free(&c);
	mbedtls_pk_free(&pk);
	return res;
}

static TEE_Result cmd_press(uint32_t pt)
{
	if (pt != TEE_PARAM_TYPES(TEE_PARAM_TYPE_NONE,
				  TEE_PARAM_TYPE_NONE,
				  TEE_PARAM_TYPE_NONE,
				  TEE_PARAM_TYPE_NONE))
		return TEE_ERROR_BAD_PARAMETERS;
	return wait_presence();
}

TEE_Result TA_CreateEntryPoint(void)
{
	return TEE_SUCCESS;
}

void TA_DestroyEntryPoint(void)
{
}

TEE_Result TA_OpenSessionEntryPoint(uint32_t pt __unused,
					TEE_Param params[TEE_NUM_PARAMS] __unused,
					void **sess __unused)
{
	return TEE_SUCCESS;
}

void TA_CloseSessionEntryPoint(void *sess __unused)
{
}

TEE_Result TA_InvokeCommandEntryPoint(void *sess __unused, uint32_t cmd,
					  uint32_t pt,
					  TEE_Param params[TEE_NUM_PARAMS])
{
	switch (cmd) {
	case SYNCRO_APP_CMD_CERT:
		return cmd_cert(pt, params);
	case SYNCRO_APP_CMD_SIGN_VERITY:
		return cmd_sign_verity(pt, params);
	case SYNCRO_APP_CMD_PRESS:
		return cmd_press(pt);
	default:
		return TEE_ERROR_NOT_SUPPORTED;
	}
}
