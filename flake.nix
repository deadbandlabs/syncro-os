# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright 2026 Deadband Inc.
#
# Pins live in modules/dbl-buildroot/inputs.nix and are self-fetched by lib.nix
{
  description = "syncro-os system image";

  nixConfig = {
    extra-substituters = [ "https://deadbandlabs.cachix.org" ];
    extra-trusted-public-keys = [
      "deadbandlabs.cachix.org-1:AizLR4DbQ0dbgsuZ0Dv+11iAc8N8JVuXjysDjihY0no="
    ];
  };

  inputs = { };

  outputs =
    _:
    (import ./modules/dbl-buildroot/lib.nix).mkProject {
      name = "syncro-os";
      board = "myd-yf135";
      extraExternalSrcs = [ ./overlay ];
      configFragment = ./overlay/syncro-os.fragment;
      # Project-local lock covering overlay-selected packages (e.g. sdl2).
      # Regenerate with `make nix-lock`.
      lockfile = ./buildroot.lock;
    };
}
