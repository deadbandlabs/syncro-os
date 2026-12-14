# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.

HID_FANATECFF_VERSION = 0.3.2
HID_FANATECFF_SITE = $(BR2_EXTERNAL_SYNCRO_OS_PATH)/external/hid-fanatecff
HID_FANATECFF_SITE_METHOD = local
HID_FANATECFF_SOURCE =
HID_FANATECFF_LICENSE = GPL-2.0
HID_FANATECFF_LICENSE_FILES = LICENSE

# Local-site packages skip Buildroot's patch step
# apply this package's patches after the rsync
define HID_FANATECFF_APPLY_LOCAL_PATCHES
	for p in $(HID_FANATECFF_PKGDIR)/*.patch; do \
		patch -R -p1 -s -f --dry-run -d $(@D) < $$p >/dev/null 2>&1 || \
		patch -p1 -F0 -g0 -t --no-backup-if-mismatch -d $(@D) < $$p || exit 1; \
	done
endef
HID_FANATECFF_POST_RSYNC_HOOKS += HID_FANATECFF_APPLY_LOCAL_PATCHES

$(eval $(kernel-module))
$(eval $(generic-package))
