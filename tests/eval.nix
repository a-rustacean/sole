{ build, nixpkgs, system }:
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
    }];
  };
in
{
  module-options =
    assert example.config.app.name == "example";
    assert example.config.user.home == "/data/data/dev.example.sole/files/home";
    assert example.config.appearance.font.size == 18;
    assert example.config.appearance.font.name == null;
    assert example.config.terminal.colors.background == "#123456";
    assert pkgs.lib.hasInfix "experimental-features = nix-command flakes"
      example.config.environment.etc."nix/nix.conf".text;
    pkgs.runCommand "sole-module-options" { } "touch $out";
}
