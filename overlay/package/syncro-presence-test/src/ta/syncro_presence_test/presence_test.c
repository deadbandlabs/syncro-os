// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright 2026 Deadband Inc.
/*
 * Debug-only caller of the user presence PTA.
 * WAIT arms and polls until the request ends. ARM, POLL and DISARM issue
 * one PTA command each on a PTA session kept with this TA session.
 */
#include <presence_test.h>
#include <pta_user_indicator.h>
#include <pta_user_presence.h>
#include <tee_internal_api.h>

static const TEE_UUID pta_uuid = PTA_USER_PRESENCE_UUID;
static const TEE_UUID ind_uuid = PTA_USER_INDICATOR_UUID;

/*
 * Per TA session: PTA session used by ARM/POLL/DISARM, opened on first ARM.
 * Allocated because the invoke entry point gets sess_ctx by value.
 */
struct test_sess {
	TEE_TASessionHandle pta;
	TEE_TASessionHandle ind;
};

TEE_Result TA_CreateEntryPoint(void)
{
	return TEE_SUCCESS;
}

void TA_DestroyEntryPoint(void)
{
}

TEE_Result TA_OpenSessionEntryPoint(uint32_t param_types __unused,
					TEE_Param params[TEE_NUM_PARAMS] __unused,
					void **sess_ctx)
{
	struct test_sess *ts = TEE_Malloc(sizeof(*ts), TEE_MALLOC_FILL_ZERO);

	if (!ts)
		return TEE_ERROR_OUT_OF_MEMORY;

	ts->pta = TEE_HANDLE_NULL;
	ts->ind = TEE_HANDLE_NULL;
	*sess_ctx = ts;

	return TEE_SUCCESS;
}

void TA_CloseSessionEntryPoint(void *sess_ctx)
{
	struct test_sess *ts = sess_ctx;

	/* Closing the PTA session releases a held request */
	TEE_CloseTASession(ts->pta);
	TEE_CloseTASession(ts->ind);
	TEE_Free(ts);
}

static TEE_Result pta_call(TEE_TASessionHandle s, uint32_t cmd,
			   uint32_t value)
{
	TEE_Param p[TEE_NUM_PARAMS] = { };
	uint32_t pt = TEE_PARAM_TYPES(TEE_PARAM_TYPE_NONE, TEE_PARAM_TYPE_NONE,
					  TEE_PARAM_TYPE_NONE, TEE_PARAM_TYPE_NONE);

	if (cmd == PTA_USER_PRESENCE_CMD_ARM) {
		pt = TEE_PARAM_TYPES(TEE_PARAM_TYPE_VALUE_INPUT,
					 TEE_PARAM_TYPE_NONE, TEE_PARAM_TYPE_NONE,
					 TEE_PARAM_TYPE_NONE);
		p[0].value.a = value;
	}

	return TEE_InvokeTACommand(s, TEE_TIMEOUT_INFINITE, cmd, pt, p, NULL);
}

static TEE_Result cmd_wait(uint32_t param_types,
			   TEE_Param params[TEE_NUM_PARAMS])
{
	TEE_TASessionHandle s = TEE_HANDLE_NULL;
	TEE_Result res = TEE_ERROR_GENERIC;
	uint32_t polls = 0;

	if (param_types != TEE_PARAM_TYPES(TEE_PARAM_TYPE_VALUE_INPUT,
					   TEE_PARAM_TYPE_VALUE_OUTPUT,
					   TEE_PARAM_TYPE_NONE,
					   TEE_PARAM_TYPE_NONE))
		return TEE_ERROR_BAD_PARAMETERS;

	res = TEE_OpenTASession(&pta_uuid, TEE_TIMEOUT_INFINITE, 0, NULL,
				&s, NULL);
	if (res)
		return res;

	res = pta_call(s, PTA_USER_PRESENCE_CMD_ARM, params[0].value.a);
	while (!res || res == TEE_ERROR_NO_DATA) {
		if (res == TEE_ERROR_NO_DATA)
			TEE_Wait(PRESENCE_TEST_POLL_MS);
		res = pta_call(s, PTA_USER_PRESENCE_CMD_POLL, 0);
		polls++;
		if (!res)
			break;
	}

	params[1].value.a = polls;
	params[1].value.b = res;
	TEE_CloseTASession(s);

	return res;
}

static TEE_Result cmd_arm(struct test_sess *ts, uint32_t param_types,
			  TEE_Param params[TEE_NUM_PARAMS])
{
	TEE_Result res = TEE_ERROR_GENERIC;

	if (param_types != TEE_PARAM_TYPES(TEE_PARAM_TYPE_VALUE_INPUT,
					   TEE_PARAM_TYPE_NONE,
					   TEE_PARAM_TYPE_NONE,
					   TEE_PARAM_TYPE_NONE))
		return TEE_ERROR_BAD_PARAMETERS;

	if (ts->pta == TEE_HANDLE_NULL) {
		res = TEE_OpenTASession(&pta_uuid, TEE_TIMEOUT_INFINITE, 0,
					NULL, &ts->pta, NULL);
		if (res)
			return res;
	}

	return pta_call(ts->pta, PTA_USER_PRESENCE_CMD_ARM, params[0].value.a);
}

/* POLL or DISARM on the kept PTA session */
static TEE_Result cmd_single(struct test_sess *ts, uint32_t pta_cmd,
				 uint32_t param_types)
{
	if (param_types != TEE_PARAM_TYPES(TEE_PARAM_TYPE_NONE,
					   TEE_PARAM_TYPE_NONE,
					   TEE_PARAM_TYPE_NONE,
					   TEE_PARAM_TYPE_NONE))
		return TEE_ERROR_BAD_PARAMETERS;

	if (ts->pta == TEE_HANDLE_NULL)
		return TEE_ERROR_BAD_STATE;

	return pta_call(ts->pta, pta_cmd, 0);
}

/* Indicator ACTIVATE or DEACTIVATE on the kept indicator PTA session */
static TEE_Result cmd_ind(struct test_sess *ts, uint32_t pta_cmd,
			  uint32_t param_types)
{
	TEE_Result res = TEE_ERROR_GENERIC;

	if (param_types != TEE_PARAM_TYPES(TEE_PARAM_TYPE_NONE,
					   TEE_PARAM_TYPE_NONE,
					   TEE_PARAM_TYPE_NONE,
					   TEE_PARAM_TYPE_NONE))
		return TEE_ERROR_BAD_PARAMETERS;

	if (ts->ind == TEE_HANDLE_NULL) {
		res = TEE_OpenTASession(&ind_uuid, TEE_TIMEOUT_INFINITE, 0,
					NULL, &ts->ind, NULL);
		if (res)
			return res;
	}

	return TEE_InvokeTACommand(ts->ind, TEE_TIMEOUT_INFINITE, pta_cmd,
				   param_types, NULL, NULL);
}

TEE_Result TA_InvokeCommandEntryPoint(void *sess_ctx, uint32_t cmd,
					  uint32_t param_types,
					  TEE_Param params[TEE_NUM_PARAMS])
{
	switch (cmd) {
	case PRESENCE_TEST_CMD_WAIT:
		return cmd_wait(param_types, params);
	case PRESENCE_TEST_CMD_ARM:
		return cmd_arm(sess_ctx, param_types, params);
	case PRESENCE_TEST_CMD_POLL:
		return cmd_single(sess_ctx, PTA_USER_PRESENCE_CMD_POLL,
				  param_types);
	case PRESENCE_TEST_CMD_DISARM:
		return cmd_single(sess_ctx, PTA_USER_PRESENCE_CMD_DISARM,
				  param_types);
	case PRESENCE_TEST_CMD_IND_ON:
		return cmd_ind(sess_ctx, PTA_USER_INDICATOR_CMD_ACTIVATE,
				   param_types);
	case PRESENCE_TEST_CMD_IND_OFF:
		return cmd_ind(sess_ctx, PTA_USER_INDICATOR_CMD_DEACTIVATE,
				   param_types);
	default:
		return TEE_ERROR_NOT_SUPPORTED;
	}
}
