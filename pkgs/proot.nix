{ callPackage, lib, nixpkgs, system, targetSystem }:

let
  upstream = ../upstream/nix-on-droid/pkgs;
  pkgsCross = import nixpkgs {
    localSystem = system;
    crossSystem = {
      config = "${lib.removeSuffix "-linux" targetSystem}-unknown-linux-android";
      androidSdkVersion = "24";
      androidNdkVersion = "28";
      useAndroidPrebuilt = true;
      useLLVM = true;
      isStatic = true;
    };
    config = {
      android_sdk.accept_license = true;
      allowUnfree = true;
    };
  };
  talloc = callPackage (upstream + "/cross-compiling/talloc-static.nix") { inherit pkgsCross; };
in
(pkgsCross.callPackage (upstream + "/proot-termux") {
  inherit talloc;
  stdenv = pkgsCross.stdenvAdapters.makeStaticBinaries pkgsCross.stdenv;
}).overrideAttrs (old: {
  # Match the static ET_EXEC format of upstream Nix-on-Droid's PRoot.
  # The NDK wrapper's static PIE build crashed at startup on a real device.
  LDFLAGS = (old.LDFLAGS or [ ]) ++ [ "-no-pie" ];
  postPatch = (old.postPatch or "") + ''
    substituteInPlace src/GNUmakefile \
      --replace-fail '+= -static -nostdlib' '+= -static -no-pie -nostdlib'
  '';
  postInstall = (old.postInstall or "") + ''
    LC_ALL=C "${pkgsCross.stdenv.cc.targetPrefix}readelf" -h "$out/bin/proot-static" \
      | grep -Eq 'Type:[[:space:]]+EXEC'
  '';
})
