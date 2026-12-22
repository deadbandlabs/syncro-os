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
    # Apps (cogboxd) + xferd source, only fetched by *-src outputs
    # For local dev against a working tree:
    #   nix build .#image-cogbox-src --override-input syncro-apps path:../syncro-cogbox
    # Update with `nix flake update syncro-apps`
    syncro-apps.url = "git+https://git.dbl.sh/deadbandinc/syncro-apps";
  };

  outputs =
    { self, syncro-apps, ... }:
    let
      system = "x86_64-linux";
      # dbl-buildroot's nixpkgs pin, the one the image build uses. `<app>-overlay`
      # (make path) then matches the overlay derivation inside the nix image
      pkgs =
        (builtins.getFlake (import ./modules/dbl-buildroot/inputs.nix).nixpkgs.url)
        .legacyPackages.${system};

      # Built-in app, runs until an app sysext is installed
      # Any syncro-apps.json overlay name, image-<app> / <app>-overlay below
      # Debug CI takes APP from the Makefile, keep both in sync
      defaultApp = "cogbox";

      # os-release with the commit as BUILD_ID, stacked over rootfs-overlay
      buildId = if self ? shortRev then self.shortRev else self.dirtyShortRev or "dirty";
      buildIdOverlay = pkgs.runCommand "syncro-build-id-overlay" { } ''
        install -Dm644 ${./overlay/rootfs-overlay/usr/lib/os-release} $out/usr/lib/os-release
        echo 'BUILD_ID=${buildId}' >>$out/usr/lib/os-release
      '';

      # dbl-buildroot commit for the U-Boot version, nix has no .git to describe
      # pre-commit rev = submodule SHA (from dbl-buildroot-pinned-shas hook)
      dblRev = builtins.match ".*/dbl-buildroot\n +rev: ([0-9a-f]{7})[0-9a-f]{33}\n.*" (
        builtins.readFile ./.pre-commit-config.yaml
      );
      configFragment =
        if dblRev == null then
          throw "no dbl-buildroot rev in .pre-commit-config.yaml"
        else
          pkgs.writeText "syncro-os.fragment" ''
            ${builtins.readFile ./overlay/syncro-os.fragment}
            BR2_PACKAGE_SYNCRO_BL33_VERSION="${builtins.head dblRev}"
          '';

      # syncro-apps CI artifact overlays.json (publish-overlays)
      prebuilt = builtins.fromJSON (builtins.readFile ./syncro-apps.json);
      apps = builtins.attrNames prebuilt.overlays;

      # Requires experimental feature fetch-closure
      prebuiltOverlay =
        app:
        let
          sdk = builtins.unsafeDiscardStringContext (toString project.packages.${system}.toolchain);
        in
        if prebuilt.sdk != sdk then
          throw "syncro-apps.json sdk ${prebuilt.sdk} != image toolchain ${sdk}, use ${app}-overlay-src or update syncro-apps.json"
        else
          builtins.fetchClosure {
            fromStore = "https://deadbandlabs.cachix.org";
            inherit (prebuilt.overlays.${app}) fromPath toPath;
          };

      srcOverlay =
        { sdk, app }:
        syncro-apps.lib.mkOsOverlay {
          inherit sdk pkgs app;
        };

      mkOs =
        app: src:
        (import ./modules/dbl-buildroot/lib.nix).mkProject {
          name = "syncro-os";
          board = "myc-yf135";
          extraExternalSrcs = [ ./overlay ];
          inherit configFragment;
          # Debug-only additions, used by `make debug` and `nix build .#debug`
          configFragmentDebug = ./overlay/syncro-os-debug.fragment;
          # Project-local lock covering overlay-selected packages (e.g. sdl2)
          # Regenerate with `make nix-lock`
          lockfile = ./buildroot.lock;
          # Inject xferd + the built-in app and BUILD_ID into the rootfs
          extraRootfsOverlays = { sdk, pkgs }: [
            (if src then srcOverlay { inherit sdk app; } else prebuiltOverlay app)
            buildIdOverlay
          ];
        };

      project = mkOs defaultApp false;

      # Makefile resolves the name via DBL_BR_NIX_ROOTFS_OVERLAYS
      appPackages = pkgs.lib.genAttrs apps (app: {
        "image-${app}" = (mkOs app false).packages.${system}.default;
        "image-${app}-src" = (mkOs app true).packages.${system}.default;
        "${app}-overlay" = prebuiltOverlay app;
        "${app}-overlay-src" = srcOverlay {
          sdk = project.packages.${system}.toolchain;
          inherit app;
        };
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
          // pkgs.lib.foldl' (acc: app: acc // appPackages.${app}) { } apps
          // {
            build-id-overlay = buildIdOverlay;
          };
      };
    };
}
