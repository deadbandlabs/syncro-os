# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright 2026 Deadband Inc.

HSHIFTER_VERSION = 1
HSHIFTER_SITE = $(BR2_EXTERNAL_SYNCRO_OS_PATH)/external/hshifter-simple
HSHIFTER_SITE_METHOD = local
HSHIFTER_SOURCE =
HSHIFTER_LICENSE = MIT
HSHIFTER_LICENSE_FILES = LICENSE

# Build in package staging dir by copying source first
define HSHIFTER_BUILD_CMDS
	$(MAKE) CC="$(TARGET_CC)" \
		CFLAGS="$(TARGET_CFLAGS)" \
		LDFLAGS="$(TARGET_LDFLAGS)" \
		-C $(@D) hshifter
endef

define HSHIFTER_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/hshifter $(TARGET_DIR)/usr/bin/hshifter
endef

$(eval $(generic-package))
