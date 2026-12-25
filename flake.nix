{
  description = "sole, a builder for offline-first Nix terminals on Android";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    stable.url = "github:NixOS/nixpkgs/nixos-26.11";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager-stable = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "stable";
    };

    # These inputs pin the Android build tools independently of the on-device packages.
    android-tools.url = "github:nixos/nixpkgs/ee930f9755f58096ac6e8ca94a1887e0534e2d81";
    gradle2nix.url = "github:tadfisher/gradle2nix/v2";
  };

  outputs = inputs@{ nixpkgs, stable, ... }:
    let
      inherit (nixpkgs) lib;
      system = "x86_64-linux";
      mkSole = import ./lib/mk-sole.nix { inherit inputs; };
      build = args: mkSole ({ inherit system; } // args);

      unstableChannel = {
        inherit nixpkgs;
        homeManager = inputs.home-manager;
      };
      stableChannel = {
        nixpkgs = stable;
        homeManager = inputs.home-manager-stable;
      };

      morphePkgs = channel: platform: import channel {
        system = platform;
        config.allowUnfreePredicate = package:
          builtins.elem (channel.lib.getName package) [ "youtube.apk" "youtube-music.apk" ];
      };
      buildFull = channel: applicationId: build (channel // {
        targetSystem = "aarch64-linux";
        pkgs = morphePkgs channel.nixpkgs "aarch64-linux";
        modules = [
          ./configurations/morphe
          ({ pkgs, ... }: {
            app = {
              inherit applicationId;
              name = "sole full";
            };
            environment.packages = [ (pkgs.callPackage ./pkgs/sole-rebuild-tools.nix { }) ];
          })
        ];
      });
      buildSmoke = channel: build (channel // {
        targetSystem = "x86_64-linux";
        modules = [{
          app.applicationId = "io.github.arustacean.sole.smoke";
          sole.testBuild = true;
        }];
      });

      unstableSole = build unstableChannel;
      stableSole = build (stableChannel // {
        modules = [{ app.applicationId = "io.github.arustacean.sole.stable"; }];
      });
      configurations = {
        default = unstableSole;
        stable = stableSole;
        minimal-unstable = unstableSole;
        minimal-stable = stableSole;
        full-unstable = buildFull unstableChannel "io.github.arustacean.sole.full";
        full-stable = buildFull stableChannel "io.github.arustacean.sole.full.stable";
      };
      solePackages = lib.mapAttrs (_: configuration: configuration.apk) configurations // {
        unstable = unstableSole.apk;
        inherit (unstableSole) bootstrap proot;
        bootstrap-stable = stableSole.bootstrap;
        smoke = (buildSmoke unstableChannel).apk;
        smoke-stable = (buildSmoke stableChannel).apk;
        android-signing-tools = unstableSole.signingTools;
      };

      patchedPackages = platform:
        let
          configuration = build {
            targetSystem = platform;
            pkgs = morphePkgs nixpkgs platform;
            modules = [ ./configurations/morphe ];
          };
        in
        lib.mapAttrs' (name: apk: lib.nameValuePair "morphe-${name}" apk) configuration.morpheApks;
    in
    {
      nixOnDroidConfigurations = configurations;
      lib = {
        inherit mkSole;
        mkPatchedApk = import ./lib/mk-patched-apk.nix;
        morpheDefaults = ./configurations/morphe;
      };
      packages = lib.genAttrs [ system "aarch64-linux" "aarch64-darwin" ] (platform:
        let pkgs = nixpkgs.legacyPackages.${platform};
        in {
          morphe = pkgs.callPackage ./pkgs/morphe.nix { };
          downloader = pkgs.callPackage ./pkgs/downloader.nix { };
          sole-rebuild = pkgs.callPackage ./pkgs/sole-rebuild.nix { };
        }
        // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux (patchedPackages platform)
        // lib.optionalAttrs (platform == system) solePackages);
      checks.${system} = import ./tests/eval.nix { inherit build nixpkgs system; };
      templates.default = {
        path = ./templates/default;
        description = "A customized sole app with GitHub Actions releases";
      };
    };
}
