# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.

SYNCRO_PRESENCE_TEST_VERSION = 1
SYNCRO_PRESENCE_TEST_SITE = $(SYNCRO_PRESENCE_TEST_PKGDIR)/src
SYNCRO_PRESENCE_TEST_SITE_METHOD = local
SYNCRO_PRESENCE_TEST_SOURCE =
SYNCRO_PRESENCE_TEST_LICENSE = GPL-2.0-or-later
SYNCRO_PRESENCE_TEST_DEPENDENCIES = optee-client

define SYNCRO_PRESENCE_TEST_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -Wall -Wextra \
		-I$(@D)/ta/syncro_presence_test -o $(@D)/presence-test \
		$(@D)/presence-test.c -lteec
endef

define SYNCRO_PRESENCE_TEST_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/presence-test \
		$(TARGET_DIR)/usr/bin/presence-test
endef

$(eval $(generic-package))
