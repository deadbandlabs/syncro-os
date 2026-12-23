// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright 2026 Deadband Inc.
/*
 * syncro-app-sign: client of the syncro_app TA (unit app signing key)
 *
 * Usage:
 *   syncro-app-sign cert OUT              unit certificate, PEM
 *   syncro-app-sign verity ROOTHASH OUT   PKCS#7 DER over the root hash
 *                                         (64 hex), after a new SW3 press
 *   syncro-app-sign press                 user approval only: LED red, wait
 *                                         for a new SW3 press, no signature
 *   syncro-app-sign local-key KEY CERT    throwaway P-384 key + self-signed
 *                                         cert (PEM) for a local RAUC bundle,
 *                                         no TA
 *   syncro-app-sign verify P7 ROOTHASH DIR...
 *                                         check a verity PKCS#7 (DER) over
 *                                         the hex root hash against the
 *                                         .crt files in DIRs, as systemd does
 *                                         (NOINTERN|NOVERIFY), no TA
 *   syncro-app-sign check-cert CERT       app creator certificate: one PEM
 *                                         X.509, P-384 key, no TA
 * Exit: 0 ok, 2 no press within the timeout, 1 error or cancelled (SIGINT,
 * SIGTERM, SIGHUP on verity/press; verify: no match)
 */
#include <dirent.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <openssl/ec.h>
#include <openssl/evp.h>
#include <openssl/obj_mac.h>
#include <openssl/pem.h>
#include <openssl/pkcs7.h>
#include <openssl/x509.h>
#include <syncro_app.h>
#include <tee_client_api.h>

static const TEEC_UUID uuid = SYNCRO_APP_UUID;
static atomic_int cancelled;
static atomic_int invoking;

/* TEEC_RequestCancellation takes a mutex, wait for the signal here */
static void *cancel_thread(void *arg)
{
	TEEC_Operation *op = arg;
	sigset_t set;
	int sig;

	sigemptyset(&set);
	sigaddset(&set, SIGINT);
	sigaddset(&set, SIGTERM);
	sigaddset(&set, SIGHUP);
	/* Main sends SIGUSR1 to stop the wait when the invoke returns */
	sigaddset(&set, SIGUSR1);
	if (sigwait(&set, &sig))
		return NULL;
	if (sig == SIGUSR1)
		return NULL;
	atomic_store(&cancelled, 1);
	while (atomic_load(&invoking)) {
		struct timespec ts = { .tv_nsec = 100000000 };

		TEEC_RequestCancellation(op);
		nanosleep(&ts, NULL);
	}
	return NULL;
}

static int usage(void)
{
	fprintf(stderr,
		"usage: syncro-app-sign cert OUT\n"
		"       syncro-app-sign verity ROOTHASH OUT\n"
		"       syncro-app-sign press\n"
		"       syncro-app-sign local-key KEY CERT\n"
		"       syncro-app-sign verify P7 ROOTHASH DIR...\n"
		"       syncro-app-sign check-cert CERT\n");
	return 1;
}

static int parse_hex(const char *s, uint8_t *out, size_t len)
{
	if (strlen(s) != 2 * len)
		return -1;
	for (size_t i = 0; i < len; i++)
		if (sscanf(s + 2 * i, "%2hhx", &out[i]) != 1)
			return -1;
	return 0;
}

static int write_file(const char *path, const char *pre, const uint8_t *buf,
			  size_t len, const char *post)
{
	FILE *f = fopen(path, "wb");
	int ok = 0;

	if (!f) {
		perror(path);
		return -1;
	}
	ok = fputs(pre, f) >= 0 && fwrite(buf, 1, len, f) == len &&
		 fputs(post, f) >= 0;
	if (fclose(f) || !ok) {
		perror(path);
		return -1;
	}
	return 0;
}

/* Base64 PEM body, 64 columns */
static char *pem_body(const uint8_t *der, size_t len, size_t *out_len)
{
	static const char b64[] =
		"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
	char *out = malloc(len * 2 + 8);
	size_t o = 0;
	size_t col = 0;

	if (!out)
		return NULL;
	for (size_t i = 0; i < len; i += 3) {
		uint32_t v = der[i] << 16;

		if (i + 1 < len)
			v |= der[i + 1] << 8;
		if (i + 2 < len)
			v |= der[i + 2];
		out[o++] = b64[v >> 18 & 63];
		out[o++] = b64[v >> 12 & 63];
		out[o++] = i + 1 < len ? b64[v >> 6 & 63] : '=';
		out[o++] = i + 2 < len ? b64[v & 63] : '=';
		col += 4;
		if (col == 64 || i + 3 >= len) {
			out[o++] = '\n';
			col = 0;
		}
	}
	*out_len = o;
	return out;
}

/* Throwaway key: only use is the RAUC transport signature */
static int local_key(const char *key_path, const char *crt_path)
{
	EVP_PKEY *k = EVP_EC_gen("P-384");
	X509 *x = X509_new();
	X509_NAME *n = NULL;
	FILE *f = NULL;
	int rc = 1;

	if (!k || !x)
		goto out;
	n = X509_get_subject_name(x);
	if (!X509_set_version(x, 2) ||
		!ASN1_INTEGER_set(X509_get_serialNumber(x), 1) ||
		!X509_gmtime_adj(X509_getm_notBefore(x), -60) ||
		!X509_gmtime_adj(X509_getm_notAfter(x), 3600) ||
		!X509_NAME_add_entry_by_txt(n, "CN", MBSTRING_ASC,
					(const unsigned char *)"syncro-local",
					-1, -1, 0) ||
		!X509_set_issuer_name(x, n) || !X509_set_pubkey(x, k) ||
		!X509_sign(x, k, EVP_sha384()))
		goto out;
	f = fopen(key_path, "w");
	if (!f || !PEM_write_PrivateKey(f, k, NULL, NULL, 0, NULL, NULL) ||
		fclose(f))
		goto out;
	f = fopen(crt_path, "w");
	if (!f || !PEM_write_X509(f, x) || fclose(f))
		goto out;
	f = NULL;
	rc = 0;
out:
	if (rc)
		fprintf(stderr, "syncro-app-sign: local key failed\n");
	X509_free(x);
	EVP_PKEY_free(k);
	return rc;
}

/* Every .crt (PEM) in dir into certs; unreadable files are skipped */
static int load_certs(STACK_OF(X509) *certs, const char *dir)
{
	DIR *d = opendir(dir);
	struct dirent *e;

	if (!d)
		return 0;
	while ((e = readdir(d))) {
		size_t n = strlen(e->d_name);
		char path[512];
		FILE *f;
		X509 *x;

		if (n < 5 || strcmp(e->d_name + n - 4, ".crt") ||
			snprintf(path, sizeof(path), "%s/%s", dir, e->d_name) >=
				(int)sizeof(path))
			continue;
		f = fopen(path, "r");
		if (!f)
			continue;
		x = PEM_read_X509(f, NULL, NULL, NULL);
		fclose(f);
		if (x && !sk_X509_push(certs, x)) {
			X509_free(x);
			closedir(d);
			return -1;
		}
	}
	closedir(d);
	return 0;
}

/*
 * Same check as systemd 256 userspace verity (dissect-image.c):
 * PKCS7_verify(NOINTERN | NOVERIFY) over the hex root hash, signer from the
 * trusted certs only. Catches a bad image before it replaces the app
 */
static int verify(const char *p7_path, const char *hex, int ndirs,
		  char **dirs)
{
	uint8_t rh[SYNCRO_APP_ROOT_HASH_LEN];
	STACK_OF(X509) *certs = sk_X509_new_null();
	PKCS7 *p7 = NULL;
	BIO *data = NULL;
	FILE *f = NULL;
	int rc = 1;

	if (parse_hex(hex, rh, sizeof(rh)))
		return usage();
	if (!certs)
		goto out;
	for (int i = 0; i < ndirs; i++)
		if (load_certs(certs, dirs[i]))
			goto out;
	if (!sk_X509_num(certs)) {
		fprintf(stderr, "syncro-app-sign: no trusted certificates\n");
		goto out;
	}
	f = fopen(p7_path, "rb");
	if (!f) {
		perror(p7_path);
		goto out;
	}
	p7 = d2i_PKCS7_fp(f, NULL);
	data = BIO_new_mem_buf(hex, -1);
	if (!p7 || !data) {
		fprintf(stderr, "syncro-app-sign: bad signature\n");
		goto out;
	}
	if (PKCS7_verify(p7, certs, NULL, data, NULL,
			 PKCS7_NOINTERN | PKCS7_NOVERIFY) == 1)
		rc = 0;
	else
		fprintf(stderr, "syncro-app-sign: signer not trusted\n");
out:
	if (f)
		fclose(f);
	BIO_free(data);
	PKCS7_free(p7);
	sk_X509_pop_free(certs, X509_free);
	return rc;
}

/*
 * App creator certificate: exactly one PEM certificate, nothing else, P-384
 * EC key
 */
static int check_cert(const char *path)
{
	FILE *f = fopen(path, "r");
	X509 *x = NULL;
	X509 *extra = NULL;
	EVP_PKEY *k = NULL;
	char curve[32] = "";
	int rc = 1;

	if (!f) {
		perror(path);
		return 1;
	}
	x = PEM_read_X509(f, NULL, NULL, NULL);
	if (!x) {
		fprintf(stderr, "syncro-app-sign: not a PEM certificate\n");
		goto out;
	}
	extra = PEM_read_X509(f, NULL, NULL, NULL);
	if (extra) {
		fprintf(stderr, "syncro-app-sign: more than one certificate\n");
		goto out;
	}
	k = X509_get0_pubkey(x);
	if (!k || EVP_PKEY_get_base_id(k) != EVP_PKEY_EC ||
		!EVP_PKEY_get_utf8_string_param(k, "group", curve, sizeof(curve),
						NULL) ||
		strcmp(curve, SN_secp384r1)) {
		fprintf(stderr, "syncro-app-sign: key must be P-384\n");
		goto out;
	}
	rc = 0;
out:
	X509_free(extra);
	X509_free(x);
	fclose(f);
	return rc;
}

int main(int argc, char **argv)
{
	TEEC_Context ctx;
	TEEC_Session sess;
	TEEC_Operation op = { };
	uint8_t rh[SYNCRO_APP_ROOT_HASH_LEN] = { };
	uint8_t out[SYNCRO_APP_P7_MAX] = { };
	uint32_t origin = 0;
	TEEC_Result res = TEEC_ERROR_GENERIC;
	uint32_t cmd = 0;
	const char *path = NULL;
	pthread_t cancel_tid;
	sigset_t sigs;
	int cancel = 0;
	int cancel_started = 0;
	int rc = 1;

	if (argc == 4 && !strcmp(argv[1], "local-key"))
		return local_key(argv[2], argv[3]);
	if (argc == 3 && !strcmp(argv[1], "check-cert"))
		return check_cert(argv[2]);
	if (argc >= 5 && !strcmp(argv[1], "verify"))
		return verify(argv[2], argv[3], argc - 4, argv + 4);
	if (argc == 3 && !strcmp(argv[1], "cert")) {
		cmd = SYNCRO_APP_CMD_CERT;
		path = argv[2];
		op.paramTypes = TEEC_PARAM_TYPES(TEEC_MEMREF_TEMP_OUTPUT,
						 TEEC_NONE, TEEC_NONE,
						 TEEC_NONE);
		op.params[0].tmpref.buffer = out;
		op.params[0].tmpref.size = SYNCRO_APP_CERT_MAX;
	} else if (argc == 4 && !strcmp(argv[1], "verity")) {
		if (parse_hex(argv[2], rh, sizeof(rh)))
			return usage();
		cmd = SYNCRO_APP_CMD_SIGN_VERITY;
		path = argv[3];
		op.paramTypes = TEEC_PARAM_TYPES(TEEC_MEMREF_TEMP_INPUT,
						 TEEC_MEMREF_TEMP_OUTPUT,
						 TEEC_NONE, TEEC_NONE);
		op.params[0].tmpref.buffer = rh;
		op.params[0].tmpref.size = sizeof(rh);
		op.params[1].tmpref.buffer = out;
		op.params[1].tmpref.size = sizeof(out);
	} else if (argc == 2 && !strcmp(argv[1], "press")) {
		cmd = SYNCRO_APP_CMD_PRESS;
		op.paramTypes = TEEC_PARAM_TYPES(TEEC_NONE, TEEC_NONE,
						 TEEC_NONE, TEEC_NONE);
	} else {
		return usage();
	}

	cancel = cmd == SYNCRO_APP_CMD_SIGN_VERITY ||
		 cmd == SYNCRO_APP_CMD_PRESS;
	if (cancel) {
		sigemptyset(&sigs);
		sigaddset(&sigs, SIGINT);
		sigaddset(&sigs, SIGTERM);
		sigaddset(&sigs, SIGHUP);
		sigaddset(&sigs, SIGUSR1);
		if (pthread_sigmask(SIG_BLOCK, &sigs, NULL)) {
			fprintf(stderr, "syncro-app-sign: cannot block signals\n");
			return 1;
		}
	}

	res = TEEC_InitializeContext(NULL, &ctx);
	if (res) {
		fprintf(stderr, "syncro-app-sign: TEE context: 0x%08x\n", res);
		return 1;
	}
	res = TEEC_OpenSession(&ctx, &sess, &uuid, TEEC_LOGIN_PUBLIC, NULL,
				   NULL, &origin);
	if (res) {
		fprintf(stderr, "syncro-app-sign: open TA: 0x%08x\n", res);
		goto out_ctx;
	}
	if (cmd != SYNCRO_APP_CMD_CERT)
		fprintf(stderr, "press the button\n");
	if (cancel) {
		atomic_store(&invoking, 1);
		if (pthread_create(&cancel_tid, NULL, cancel_thread, &op)) {
			fprintf(stderr, "syncro-app-sign: cancel thread failed\n");
			TEEC_CloseSession(&sess);
			goto out_ctx;
		}
		cancel_started = 1;
	}
	res = TEEC_InvokeCommand(&sess, cmd, &op, &origin);
	if (cancel_started) {
		atomic_store(&invoking, 0);
		pthread_kill(cancel_tid, SIGUSR1);
		pthread_join(cancel_tid, NULL);
	}
	if (cancel && atomic_load(&cancelled)) {
		fprintf(stderr, "syncro-app-sign: cancelled\n");
		rc = 1;
	} else if (res == SYNCRO_APP_ERROR_TIMEOUT) {
		fprintf(stderr, "syncro-app-sign: no button press\n");
		rc = 2;
	} else if (res) {
		fprintf(stderr, "syncro-app-sign: 0x%08x (origin %u)\n", res,
			origin);
	} else if (cmd == SYNCRO_APP_CMD_CERT) {
		size_t len = 0;
		char *b = pem_body(out, op.params[0].tmpref.size, &len);

		rc = !b || write_file(path, "-----BEGIN CERTIFICATE-----\n",
					  (uint8_t *)b, len,
					  "-----END CERTIFICATE-----\n") ? 1 : 0;
		free(b);
	} else if (cmd == SYNCRO_APP_CMD_PRESS) {
		rc = 0;
	} else {
		rc = write_file(path, "", out, op.params[1].tmpref.size, "") ?
			 1 : 0;
	}
	TEEC_CloseSession(&sess);
out_ctx:
	TEEC_FinalizeContext(&ctx);
	return rc;
}
