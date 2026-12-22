# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.
# syncro-os overlay external makefile.
# Add LINUX_POST_PATCH_HOOKS, custom packages, etc. here.
include $(sort $(wildcard $(BR2_EXTERNAL_SYNCRO_OS_PATH)/package/*/*.mk))

# Added dbl-buildroot PTAs to support syncro-os
# Node in board/dts/parent-optee.dtsi
# SW3 user presence PTA
OPTEE_OS_MAKE_OPTS += CFG_USER_PRESENCE_PTA=y
# Status LED user indicator PTA
OPTEE_OS_MAKE_OPTS += CFG_USER_INDICATOR_PTA=y

# OP-TEE default is y. No secure storage user (SSK/RPMB only affected, unit keys
# are HUK_SUBKEY_UNIQUE_TA), /mnt/tee unused
OPTEE_OS_MAKE_OPTS += CFG_CORE_HUK_SUBKEY_COMPAT=n

# Requires optee_os #8387
OPTEE_OS_MAKE_OPTS += CFG_INSECURE=n

# Replaces dbl-buildroot's git describe (U-Boot version, expected-bl33-version),
# which is "unknown" in nix builds
ifneq ($(call qstrip,$(BR2_PACKAGE_SYNCRO_BL33_VERSION)),)
DBL_MP13X_VERSION := $(call qstrip,$(BR2_PACKAGE_SYNCRO_BL33_VERSION))
endif

# Programmer FIP with NAND OTP bring-up
# Runs after dbl-buildroot's UBOOT_DBL_MP13X_DEFAULT_ENV and appends
ifeq ($(BR2_PACKAGE_DBL_SERVICE),y)
define UBOOT_SYNCRO_OS_PROGRAMMER_ENV
	cat $(BR2_EXTERNAL_SYNCRO_OS_PATH)/board/uboot-env-programmer.txt >> $(@D)/dbl-default-env.txt
endef
UBOOT_PRE_BUILD_HOOKS += UBOOT_SYNCRO_OS_PROGRAMMER_ENV
endif

# Add quiet boot console used for release builds
ifeq ($(BR2_PACKAGE_SYNCRO_QUIET_BOOT)$(BR2_PACKAGE_DBL_SERVICE),y)
define UBOOT_SYNCRO_OS_QUIET_ENV
	cat $(BR2_EXTERNAL_SYNCRO_OS_PATH)/board/uboot-env-quiet.txt >> $(@D)/dbl-default-env.txt
endef
UBOOT_PRE_BUILD_HOOKS += UBOOT_SYNCRO_OS_QUIET_ENV
endif
