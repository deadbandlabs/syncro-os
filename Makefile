# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.
DBL_BR_OVERLAY  := overlay
DBL_BR_FRAGMENT := overlay/syncro-os.fragment
DBL_BR_FRAGMENT_DEBUG := overlay/syncro-os-debug.fragment

# TESTKEY=1 for local tests on open units (syncro-os-testkey.fragment)
ifeq ($(TESTKEY),1)
ifneq ($(filter debug programmer,$(MODE) $(MAKECMDGOALS)),)
$(error TESTKEY=1 is for release builds only)
endif
# concatenate CONFIG_FRAGMENT, latest line wins
_TESTKEY_FRAGMENT := output/syncro-os-testkey-merged.fragment
$(shell mkdir -p output && cat $(DBL_BR_FRAGMENT) overlay/syncro-os-testkey.fragment > $(_TESTKEY_FRAGMENT))
DBL_BR_FRAGMENT := $(_TESTKEY_FRAGMENT)
else ifneq ($(TESTKEY),)
$(error TESTKEY=$(TESTKEY): accepted: 1)
endif

# Built-in app bundled in the image, any name in syncro-apps.lib.apps
# Keep equal to defaultApp in flake.nix
APP ?= cogbox

# xferd + built-in app are built by Nix (flake input syncro-apps), not Buildroot
# Must be set before the include so parent.mk picks it up
DBL_BR_NIX_ROOTFS_OVERLAYS := $(APP)-overlay

include modules/dbl-buildroot/support/parent.mk

# Bare `make` = forward `all` to submodule (interactive shell-mode build)
# Use `make build` for the hermetic nix-build path
.DEFAULT_GOAL := all
