{ build, configurations, nixpkgs, system }:
let
  pkgs = nixpkgs.legacyPackages.${system};
  example = build {
    modules = [{
      app = {
        name = "example";
        applicationId = "dev.example.sole";
      };
      appearance.font = {
        package = null;
        size = 18;
      };
      terminal.colors.background = "#123456";
      programs.morphe = {
        enable = true;
        apps.skipped.enable = false;
      };
    }];
  };
  rebuildExample = build {
    modules = [
      ../configurations/morphe
      { programs.morphe.apps.youtube-music.enable = false; }
    ];
  };
  clonePackage = app: rebuildExample.config.programs.morphe.apps.${app}.clonePackageId;
  noGmsExample = build {
    modules = [
      ../configurations/morphe
      {
        programs.morphe.apps.youtube.enable = false;
        programs.morphe.apps.youtube-music.gmsCoreSupport = false;
      }
    ];
  };
in
{
  module-options =
    assert example.config.app.name == "example";
    assert builtins.all
      (name: configurations.${name}.config.app.name == "Sole")
      [ "minimal-unstable" "minimal-stable" "full-unstable" "full-stable" ];
    assert example.config.user.home == "/data/data/dev.example.sole/files/home";
    assert example.config.appearance.font.size == 18;
    assert example.config.appearance.font.name == null;
    assert example.config.terminal.colors.background == "#123456";
    assert builtins.elem example.config.programs.morphe.package example.config.environment.packages;
    assert !(example.morpheApks ? skipped);
    assert rebuildExample.soleRebuild.jobs == [ "youtube" ];
    assert builtins.attrNames rebuildExample.soleRebuild.inputs.apps == [ "youtube" ];
    assert builtins.attrNames rebuildExample.soleRebuild.inputs.patchSources == [ "official" ];
    assert clonePackage "youtube" == "com.google.android.youtube.sole";
    assert clonePackage "youtube-music" == "com.google.android.apps.youtube.music.sole";
    assert rebuildExample.config.programs.morphe.apps.youtube.gmsCoreSupport;
    assert rebuildExample.config.programs.morphe.apps.youtube-music.gmsCoreSupport;
    assert rebuildExample.config.programs.morphe.apps.youtube.patches."GmsCore support";
    assert rebuildExample.config.programs.morphe.apps.youtube-music.patches."GmsCore support";
    assert !noGmsExample.config.programs.morphe.apps.youtube-music.gmsCoreSupport;
    assert noGmsExample.soleRebuild.jobs == [ "youtube-music" ];
    assert pkgs.lib.hasInfix "experimental-features = nix-command flakes"
      example.config.environment.etc."nix/nix.conf".text;
    pkgs.runCommand "sole-module-options" { } "touch $out";
}
