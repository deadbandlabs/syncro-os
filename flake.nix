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

  inputs = {
    # Include git submodules (modules/dbl-buildroot) in the flake source
    self.submodules = true;
    # Apps (cogboxd) + xferd source + build recipe (lib.mkOsOverlay)
    # Cross-compiled by Nix and dropped into the rootfs as an overlay (see dbl-buildroot #18)
    # For local dev against a working tree:
    #   nix build --override-input syncro-apps path:../syncro-cogbox
    # Update with `nix flake update syncro-apps`
    syncro-apps.url = "git+https://git.dbl.sh/deadbandinc/syncro-apps";
  };

  outputs =
    { syncro-apps, ... }:
    let
      system = "x86_64-linux";
      # dbl-buildroot's nixpkgs pin, the one the image build uses. `<app>-overlay`
      # (make path) then matches the overlay derivation inside the nix image
      pkgs =
        (builtins.getFlake (import ./modules/dbl-buildroot/inputs.nix).nixpkgs.url)
        .legacyPackages.${system};

      # Built-in app, runs until an app sysext is installed
      # Any syncro-apps.lib.apps name, image-<app> / <app>-overlay below
      # Debug CI takes APP from the Makefile, keep both in sync
      defaultApp = "cogbox";

      mkOs =
        app:
        (import ./modules/dbl-buildroot/lib.nix).mkProject {
          name = "syncro-os";
          board = "myd-yf135";
          extraExternalSrcs = [ ./overlay ];
          configFragment = ./overlay/syncro-os.fragment;
          # Debug-only additions, used by `make debug` and `nix build .#debug`
          configFragmentDebug = ./overlay/syncro-os-debug.fragment;
          # Project-local lock covering overlay-selected packages (e.g. sdl2)
          # Regenerate with `make nix-lock`
          lockfile = ./buildroot.lock;
          # Inject xferd + the built-in app into the rootfs
          # syncro-apps defines install layout + enablement (lib.mkOsOverlay)
          extraRootfsOverlays = { sdk, pkgs }: [ (syncro-apps.lib.mkOsOverlay { inherit sdk pkgs app; }) ];
        };

      project = mkOs defaultApp;

      # <app>-overlay dirs, built against this image's SDK
      # Makefile resolves the name via DBL_BR_NIX_ROOTFS_OVERLAYS
      appOverlay =
        app:
        syncro-apps.lib.mkOsOverlay {
          inherit pkgs;
          sdk = project.packages.${system}.toolchain;
          inherit app;
        };

      appPackages = pkgs.lib.genAttrs syncro-apps.lib.apps (app: {
        "image-${app}" = (mkOs app).packages.${system}.default;
        "${app}-overlay" = appOverlay app;
      });
    in
    # Default image, per-app outputs above
    project
    // {
      # Release signing (tools/sign-release.sh)
      devShells = project.devShells // {
        ${system} = project.devShells.${system} // {
          sign = pkgs.mkShell {
            name = "syncro-os-sign";
            packages = [
              pkgs.openssl
              pkgs.rauc
              pkgs.squashfsTools
              pkgs.systemd
            ];
          };
        };
      };
      packages = project.packages // {
        ${system} =
          project.packages.${system}
          // pkgs.lib.foldl' (acc: app: acc // appPackages.${app}) { } syncro-apps.lib.apps;
      };
    };
}
