# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.
DBL_BR_OVERLAY  := overlay
DBL_BR_FRAGMENT := overlay/syncro-os.fragment
DBL_BR_FRAGMENT_DEBUG := overlay/syncro-os-debug.fragment

# Built-in app bundled in the image, any name in syncro-apps.lib.apps
# Keep equal to defaultApp in flake.nix
APP ?= cogbox

# xferd + built-in app are built by Nix (flake input syncro-apps), not Buildroot
# Must be set before the include so parent.mk picks it up
DBL_BR_NIX_ROOTFS_OVERLAYS := $(APP)-overlay

include modules/dbl-buildroot/support/parent.mk

# Bare `make` = forward `all` to submodule (interactive shell-mode build).
# Use `make build` for the hermetic nix-build path.
.DEFAULT_GOAL := all
