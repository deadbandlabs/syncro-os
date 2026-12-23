// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright 2026 Deadband Inc.
/*
 * Debug-only bench test of the OP-TEE user presence PTA through the
 * syncro_presence_test TA.
 *
 * presence-test [TIMEOUT_MS]
 *   Arms a request (default 10000 ms), waits for SW3, prints the result.
 *   Exit status: 0 pressed, 2 timed out, 1 any other error.
 *
 * presence-test steps STEP...
 *   Runs the steps in order on one TA session (one PTA session), printing
 *   each result. The session closes at exit, which releases any request.
 *   STEP: arm:MS   ARM with a lifetime of MS
 *         poll     one POLL
 *         disarm   DISARM
 *         ind:on   user indicator ACTIVATE
 *         ind:off  user indicator DEACTIVATE
 *         sleep:MS sleep MS in the CLI, no PTA call
 *         hold     wait for Enter on stdin (keeps the session open)
 *   Exit status: 0 if every step ran (whatever the results), 1 on usage or
 *   TEE errors. Run two in parallel to test BUSY / expired takeover.
 */
#include <presence_test.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <tee_client_api.h>
#include <time.h>

#define TEE_ERROR_TIMEOUT 0xFFFF3001

static const char *res_name(TEEC_Result res)
{
	switch (res) {
	case TEEC_SUCCESS:
		return "SUCCESS";
	case TEEC_ERROR_BAD_PARAMETERS:
		return "BAD_PARAMETERS";
	case TEEC_ERROR_BAD_STATE:
		return "BAD_STATE";
	case TEEC_ERROR_NO_DATA:
		return "NO_DATA";
	case TEEC_ERROR_BUSY:
		return "BUSY";
	case TEE_ERROR_TIMEOUT:
		return "TIMEOUT";
	default:
		return "?";
	}
}

/* Parse a positive 32-bit number of ms, 0 on error */
static unsigned long parse_ms(const char *s)
{
	char *end = NULL;
	unsigned long v = strtoul(s, &end, 0);

	if (!*s || *end || v > UINT32_MAX)
		return 0;

	return v;
}

static void sleep_ms(unsigned long ms)
{
	struct timespec ts = { .tv_sec = ms / 1000,
				   .tv_nsec = (ms % 1000) * 1000000 };

	nanosleep(&ts, NULL);
}

static TEEC_Result invoke(TEEC_Session *sess, uint32_t cmd, uint32_t ms)
{
	TEEC_Operation op = { };
	uint32_t origin = 0;
	TEEC_Result res = TEEC_ERROR_GENERIC;

	op.paramTypes = TEEC_PARAM_TYPES(TEEC_NONE, TEEC_NONE, TEEC_NONE,
					 TEEC_NONE);
	if (cmd == PRESENCE_TEST_CMD_ARM) {
		op.paramTypes = TEEC_PARAM_TYPES(TEEC_VALUE_INPUT, TEEC_NONE,
						 TEEC_NONE, TEEC_NONE);
		op.params[0].value.a = ms;
	}

	res = TEEC_InvokeCommand(sess, cmd, &op, &origin);
	if (res && origin != TEEC_ORIGIN_TRUSTED_APP)
		fprintf(stderr, "presence-test: invoke: %#x origin %u\n", res,
			origin);

	return res;
}

static int run_steps(TEEC_Session *sess, int n, char *steps[])
{
	TEEC_Result res = TEEC_ERROR_GENERIC;
	unsigned long ms = 0;
	char line[16];
	int i = 0;

	for (i = 0; i < n; i++) {
		const char *s = steps[i];

		if (!strncmp(s, "arm:", 4) && (ms = parse_ms(s + 4))) {
			res = invoke(sess, PRESENCE_TEST_CMD_ARM, ms);
		} else if (!strcmp(s, "poll")) {
			res = invoke(sess, PRESENCE_TEST_CMD_POLL, 0);
		} else if (!strcmp(s, "disarm")) {
			res = invoke(sess, PRESENCE_TEST_CMD_DISARM, 0);
		} else if (!strcmp(s, "ind:on")) {
			res = invoke(sess, PRESENCE_TEST_CMD_IND_ON, 0);
		} else if (!strcmp(s, "ind:off")) {
			res = invoke(sess, PRESENCE_TEST_CMD_IND_OFF, 0);
		} else if (!strncmp(s, "sleep:", 6) && (ms = parse_ms(s + 6))) {
			sleep_ms(ms);
			printf("%s\n", s);
			fflush(stdout);
			continue;
		} else if (!strcmp(s, "hold")) {
			printf("hold: press Enter to continue\n");
			fflush(stdout);
			if (!fgets(line, sizeof(line), stdin))
				return 1;
			continue;
		} else {
			fprintf(stderr, "presence-test: bad step %s\n", s);
			return 1;
		}
		printf("%s: %#x %s\n", s, res, res_name(res));
		fflush(stdout);
	}

	return 0;
}

static int run_wait(TEEC_Session *sess, unsigned long timeout_ms)
{
	TEEC_Operation op = { };
	uint32_t origin = 0;
	TEEC_Result res = TEEC_ERROR_GENERIC;

	op.paramTypes = TEEC_PARAM_TYPES(TEEC_VALUE_INPUT, TEEC_VALUE_OUTPUT,
					 TEEC_NONE, TEEC_NONE);
	op.params[0].value.a = timeout_ms;
	printf("armed for %lu ms, press SW3\n", timeout_ms);
	fflush(stdout);

	res = TEEC_InvokeCommand(sess, PRESENCE_TEST_CMD_WAIT, &op, &origin);
	printf("result %#x %s origin %u polls %u\n", res, res_name(res), origin,
		   op.params[1].value.a);

	if (res == TEEC_SUCCESS) {
		printf("pressed\n");
		return 0;
	}
	if (res == TEE_ERROR_TIMEOUT) {
		printf("timed out\n");
		return 2;
	}
	return 1;
}

int main(int argc, char *argv[])
{
	TEEC_UUID uuid = PRESENCE_TEST_UUID;
	TEEC_Context ctx = { };
	TEEC_Session sess = { };
	uint32_t origin = 0;
	TEEC_Result res = TEEC_ERROR_GENERIC;
	unsigned long timeout_ms = 10000;
	int steps = argc > 1 && !strcmp(argv[1], "steps");
	int rc = 1;

	if (steps ? argc < 3 : argc > 2) {
		fprintf(stderr, "usage: presence-test [TIMEOUT_MS]\n"
			"       presence-test steps arm:MS|poll|disarm|"
			"ind:on|ind:off|sleep:MS|hold...\n");
		return 1;
	}
	if (!steps && argc == 2) {
		timeout_ms = parse_ms(argv[1]);
		if (!timeout_ms) {
			fprintf(stderr, "presence-test: bad timeout %s\n",
				argv[1]);
			return 1;
		}
	}

	res = TEEC_InitializeContext(NULL, &ctx);
	if (res != TEEC_SUCCESS) {
		fprintf(stderr, "presence-test: no TEE: %#x\n", res);
		return 1;
	}
	res = TEEC_OpenSession(&ctx, &sess, &uuid, TEEC_LOGIN_PUBLIC, NULL,
				   NULL, &origin);
	if (res != TEEC_SUCCESS) {
		fprintf(stderr, "presence-test: open TA: %#x origin %u\n",
			res, origin);
		TEEC_FinalizeContext(&ctx);
		return 1;
	}

	if (steps)
		rc = run_steps(&sess, argc - 2, argv + 2);
	else
		rc = run_wait(&sess, timeout_ms);

	TEEC_CloseSession(&sess);
	TEEC_FinalizeContext(&ctx);

	return rc;
}
