/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Copyright 2026 Deadband Inc. */
/*
 * Debug-only test TA for the OP-TEE user presence PTA (SW3).
 * Shared by the TA and the presence-test CLI.
 */
#ifndef PRESENCE_TEST_H
#define PRESENCE_TEST_H

#define PRESENCE_TEST_UUID { 0x6e5aa878, 0x4222, 0x4182, \
 { 0x9a, 0x67, 0x6e, 0x1e, 0x0e, 0x5b, 0x9c, 0x15 } }

/*
 * Arm a request on a new PTA session and wait in the TA until it ends.
 * [in]  value[0].a: request lifetime in ms
 * [out] value[1].a: polls made, value[1].b: last PTA result
 * Returns the PTA's final result: TEE_SUCCESS (pressed), TEE_ERROR_TIMEOUT,
 * or the error from arm/poll.
 */
#define PRESENCE_TEST_CMD_WAIT 0

/*
 * Single PTA commands on a PTA session kept with this TA session (opened on
 * the first ARM, closed with this TA session, which releases its request).
 * They let the bench leave a request pending, let it expire unpolled, poll
 * once, or disarm.
 * ARM:    [in] value[0].a: request lifetime in ms. Returns the PTA's result.
 * POLL:   no params. Returns the PTA's result, TEE_ERROR_BAD_STATE before ARM.
 * DISARM: no params. Returns the PTA's result, TEE_ERROR_BAD_STATE before ARM.
 */
#define PRESENCE_TEST_CMD_ARM 1
#define PRESENCE_TEST_CMD_POLL 2
#define PRESENCE_TEST_CMD_DISARM 3

/*
 * User indicator PTA on a PTA session kept with this TA session (opened on
 * the first ON, closed with this TA session, which deactivates it).
 * ON/OFF: no params. Returns the PTA's result.
 */
#define PRESENCE_TEST_CMD_IND_ON 4
#define PRESENCE_TEST_CMD_IND_OFF 5

/* Poll interval in ms */
#define PRESENCE_TEST_POLL_MS 50

#endif /* PRESENCE_TEST_H */
