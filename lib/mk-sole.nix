{ inputs }:

{
  system ? "x86_64-linux",
  targetSystem ? "aarch64-linux",
  nixpkgs ? inputs.nixpkgs,
  homeManager ? inputs.home-manager,
  pkgs ? import nixpkgs { system = targetSystem; },
  modules ? [ ],
  extraSpecialArgs ? { },
}:

assert system == "x86_64-linux";
assert builtins.elem targetSystem [ "aarch64-linux" "x86_64-linux" ];
assert pkgs.stdenv.hostPlatform.system == targetSystem;

let
  upstream = ../upstream/nix-on-droid;
  lib = pkgs.lib;
  buildPkgs = import nixpkgs { inherit system; };
  androidPkgs = import inputs.android-tools {
    inherit system;
    config = {
      android_sdk.accept_license = true;
      allowUnfree = true;
    };
  };
  evaluated = import (upstream + "/modules") {
    inherit pkgs targetSystem;
    config.imports = [ ../modules/sole.nix ../configurations/default.nix ] ++ modules;
    isFlake = true;
    home-manager-path = homeManager.outPath;
    extraSpecialArgs = extraSpecialArgs // {
      soleApplicationId = evaluated.config.app.applicationId;
      soleProot = proot;
      soleRuntimeAccount = true;
      initialPackageInfo = {
        nix = evaluated.config.nix.package;
        cacert = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
      };
      soleInitialize = ''
        if [ -e /usr/lib/sole/registration ]; then
          /usr/lib/sole/initialize
        fi
      '';
    };
  };
  inherit (evaluated) config;
  proot = androidPkgs.callPackage ../pkgs/proot.nix {
    inherit system targetSystem;
    nixpkgs = inputs.android-tools;
  };
  bootstrap = buildPkgs.callPackage ../pkgs/bootstrap.nix {
    inherit config proot targetSystem evaluated;
    runtimePkgs = pkgs;
  };
  android = androidPkgs.callPackage ../pkgs/apk.nix {
    inherit config bootstrap targetSystem;
    inherit (inputs.gradle2nix.builders.${system}) buildGradlePackage;
  };
in
{
  inherit config bootstrap proot;
  inherit (evaluated) activationPackage options;
  inherit (android) apk signingTools;
}
