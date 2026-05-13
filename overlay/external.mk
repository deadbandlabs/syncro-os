# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.
# syncro-os overlay external makefile.
# Add LINUX_POST_PATCH_HOOKS, custom packages, etc. here.
include $(sort $(wildcard $(BR2_EXTERNAL_SYNCRO_OS_PATH)/package/*/*.mk))
