# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.

LOGITECH_TRUEFORCE_VERSION = v0.43.6
LOGITECH_TRUEFORCE_SITE = $(BR2_EXTERNAL_SYNCRO_OS_PATH)/external/logitech-trueforce
LOGITECH_TRUEFORCE_SITE_METHOD = local
LOGITECH_TRUEFORCE_SOURCE =
LOGITECH_TRUEFORCE_LICENSE = GPL-2.0-only
LOGITECH_TRUEFORCE_LICENSE_FILES = COPYING
# Kernel driver only (repo's userspace/SDK/tools are not built)
LOGITECH_TRUEFORCE_MODULE_SUBDIRS = mainline

# Local-site packages skip Buildroot's patch step
# apply this package's patches after the rsync
define LOGITECH_TRUEFORCE_APPLY_LOCAL_PATCHES
	for p in $(LOGITECH_TRUEFORCE_PKGDIR)/*.patch; do \
		patch -R -p1 -s -f --dry-run -d $(@D) < $$p >/dev/null 2>&1 || \
		patch -p1 -F0 -g0 -t --no-backup-if-mismatch -d $(@D) < $$p || exit 1; \
	done
endef
LOGITECH_TRUEFORCE_POST_RSYNC_HOOKS += LOGITECH_TRUEFORCE_APPLY_LOCAL_PATCHES

# Kbuild embeds `git describe` in the module banner
# Local copy has no .git, stamp the pinned version
define LOGITECH_TRUEFORCE_VERSION_STAMP
	echo $(LOGITECH_TRUEFORCE_VERSION) > $(@D)/mainline/.git_hash
endef
LOGITECH_TRUEFORCE_PRE_BUILD_HOOKS += LOGITECH_TRUEFORCE_VERSION_STAMP

$(eval $(kernel-module))
$(eval $(generic-package))
