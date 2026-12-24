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

  outputs = inputs@{ self, nixpkgs, stable, ... }:
    let
      system = "x86_64-linux";
      mkSole = import ./lib/mk-sole.nix { inherit inputs; };
      build = args: mkSole ({ inherit system; } // args);
      unstableSole = build { };
      stableSole = build {
        nixpkgs = stable;
        homeManager = inputs.home-manager-stable;
        modules = [{ app.applicationId = "io.github.arustacean.sole.stable"; }];
      };
      smoke = build {
        targetSystem = "x86_64-linux";
        modules = [{
          app.applicationId = "io.github.arustacean.sole.smoke";
          sole.testBuild = true;
        }];
      };
    in
    {
      lib = { inherit mkSole; };
      packages.${system} = {
        default = unstableSole.apk;
        unstable = unstableSole.apk;
        stable = stableSole.apk;
        bootstrap = unstableSole.bootstrap;
        proot = unstableSole.proot;
        bootstrap-stable = stableSole.bootstrap;
        smoke = smoke.apk;
        smoke-stable = (build {
          nixpkgs = stable;
          homeManager = inputs.home-manager-stable;
          targetSystem = "x86_64-linux";
          modules = [{
            app.applicationId = "io.github.arustacean.sole.smoke";
            sole.testBuild = true;
          }];
        }).apk;
        android-signing-tools = unstableSole.signingTools;
      };
      checks.${system} = import ./tests/eval.nix { inherit build nixpkgs system; };
      templates.default = {
        path = ./templates/default;
        description = "A customized sole app with GitHub Actions releases";
      };
    };
}
