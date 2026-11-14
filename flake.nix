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
    # cogboxd source + build recipe (lib.mkCogbox)
    # Cross-compiled by Nix and dropped into the rootfs as an overlay (see dbl-buildroot #18)
    # For local dev against a working tree:
    #   nix build '.?submodules=1' --override-input syncro-cogbox path:../syncro-cogbox
    # OR build externally and copy over with SCP or Zmodem
    # Update with `nix flake update syncro-cogbox`
    syncro-cogbox.url = "git+https://git.dbl.sh/deadbandinc/syncro-cogbox";
  };

  outputs =
    { syncro-cogbox, ... }:
    let
      system = "x86_64-linux";

      project = (import ./modules/dbl-buildroot/lib.nix).mkProject {
        name = "syncro-os";
        board = "myd-yf135";
        extraExternalSrcs = [ ./overlay ];
        configFragment = ./overlay/syncro-os.fragment;
        # Project-local lock covering overlay-selected packages (e.g. sdl2)
        # Regenerate with `make nix-lock`
        lockfile = ./buildroot.lock;
        # Inject cogboxd into the rootfs
        # cogbox owns its install layout + enablement (syncro-cogbox.lib.mkCogboxOverlay)
        extraRootfsOverlays = { sdk, pkgs }: [ (syncro-cogbox.lib.mkCogboxOverlay { inherit sdk pkgs; }) ];
      };
    in
    # cogbox-overlay: the rootfs overlay dir built against THIS image's SDK,
    # resolved by DBL_BR_NIX_ROOTFS_OVERLAYS for the interactive image build
    project
    // {
      # Release signing (tools/sign-release.sh)
      devShells = project.devShells // {
        ${system} = project.devShells.${system} // {
          sign =
            let
              pkgs =
                (builtins.getFlake (import ./modules/dbl-buildroot/inputs.nix).nixpkgs.url)
                .legacyPackages.${system};
            in
            pkgs.mkShell {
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
        ${system} = project.packages.${system} // {
          cogbox-overlay = syncro-cogbox.lib.mkCogboxOverlay {
            pkgs = import syncro-cogbox.inputs.nixpkgs { inherit system; };
            sdk = project.packages.${system}.toolchain;
          };
        };
      };
    };
}
