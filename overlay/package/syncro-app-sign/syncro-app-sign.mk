# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.

SYNCRO_APP_SIGN_VERSION = 1
SYNCRO_APP_SIGN_SITE = $(SYNCRO_APP_SIGN_PKGDIR)/src
SYNCRO_APP_SIGN_SITE_METHOD = local
SYNCRO_APP_SIGN_SOURCE =
SYNCRO_APP_SIGN_LICENSE = GPL-2.0-or-later
SYNCRO_APP_SIGN_DEPENDENCIES = optee-client openssl

define SYNCRO_APP_SIGN_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -Wall -Wextra \
		-I$(@D)/ta/syncro_app -o $(@D)/syncro-app-sign \
		$(@D)/syncro-app-sign.c -pthread -lteec -lcrypto
endef

define SYNCRO_APP_SIGN_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/syncro-app-sign \
		$(TARGET_DIR)/usr/bin/syncro-app-sign
endef

$(eval $(generic-package))
