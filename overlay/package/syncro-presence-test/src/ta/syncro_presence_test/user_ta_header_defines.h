/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Copyright 2026 Deadband Inc. */
#ifndef USER_TA_HEADER_DEFINES_H
#define USER_TA_HEADER_DEFINES_H

#include <presence_test.h>

#define TA_UUID			PRESENCE_TEST_UUID
#define TA_FLAGS		(TA_FLAG_SINGLE_INSTANCE | TA_FLAG_MULTI_SESSION)
#define TA_STACK_SIZE		(2 * 1024)
#define TA_DATA_SIZE		(4 * 1024)
#define TA_DESCRIPTION		"Syncro user presence test (debug only)"

#endif /* USER_TA_HEADER_DEFINES_H */
