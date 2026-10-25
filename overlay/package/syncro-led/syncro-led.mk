# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.

SYNCRO_LED_VERSION = 1
SYNCRO_LED_SITE = $(BR2_EXTERNAL_SYNCRO_OS_PATH)/external/syncro-led
SYNCRO_LED_SITE_METHOD = local
# No tarball: keeps local source out of the nix lockfile (as hshifter)
SYNCRO_LED_SOURCE =
SYNCRO_LED_LICENSE = GPL-2.0-or-later
SYNCRO_LED_LICENSE_FILES = LICENSE

define SYNCRO_LED_BUILD_CMDS
	$(MAKE) CC="$(TARGET_CC)" CFLAGS="$(TARGET_CFLAGS)" \
		LDFLAGS="$(TARGET_LDFLAGS)" -C $(@D) led-dma
endef

define SYNCRO_LED_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/led-dma $(TARGET_DIR)/usr/bin/led-dma
endef

define SYNCRO_LED_INSTALL_INIT_SYSTEMD
	$(INSTALL) -D -m 0644 $(@D)/led-dma.service \
		$(TARGET_DIR)/usr/lib/systemd/system/led-dma.service
	mkdir -p $(TARGET_DIR)/etc/systemd/system/sysinit.target.wants
	ln -sf ../../../../usr/lib/systemd/system/led-dma.service \
		$(TARGET_DIR)/etc/systemd/system/sysinit.target.wants/led-dma.service
endef

$(eval $(generic-package))
