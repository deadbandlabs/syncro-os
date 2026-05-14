# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright 2026 Deadband Inc.
# ffbtools package
#
# Set of tools for force feedback testing and debugging on GNU/Linux.

FFBTOOLS_VERSION = 5b089d3c59166001f8bbcf4ef4b01c756a1e1ac3
FFBTOOLS_SITE = https://github.com/berarma/ffbtools.git
FFBTOOLS_SITE_METHOD = git
FFBTOOLS_LICENSE_FILES = LICENSE

define FFBTOOLS_BUILD_CMDS
	mkdir -p $(@D)/build
	$(MAKE) CC="$(TARGET_CC)" LDFLAGS="$(TARGET_LDFLAGS)" -C $(@D) build/ffbplay
endef

define FFBTOOLS_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/build/ffbplay $(TARGET_DIR)/usr/bin
endef

$(eval $(generic-package))
