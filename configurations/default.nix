{ config, lib, pkgs, ... }:
{
  app = {
    name = lib.mkDefault "Sole";
    applicationId = lib.mkDefault "io.github.arustacean.sole";
    icon = lib.mkDefault ../assets/logo.png;
  };

  appearance = {
    theme = lib.mkDefault "dark";
    accent = lib.mkDefault "#cacaca";
    font = {
      package = lib.mkDefault pkgs.nerd-fonts.jetbrains-mono;
      name = lib.mkDefault (
        if config.appearance.font.package != null
           && toString config.appearance.font.package == toString pkgs.nerd-fonts.jetbrains-mono
        then "JetBrainsMonoNerdFontMono-Regular"
        else null
      );
      size = lib.mkDefault 14;
    };
  };

  terminal.colors = {
    background = lib.mkDefault (if config.appearance.theme == "light" then "#ffffff" else "#111111");
    foreground = lib.mkDefault (if config.appearance.theme == "light" then "#181818" else "#ebebeb");
    cursor = lib.mkDefault (if config.appearance.theme == "light" then "#181818" else "#ebebeb");
  };

  nix.extraOptions = lib.mkBefore ''
    build-users-group =
    experimental-features = nix-command flakes
  '';
  environment.motd = lib.mkDefault null;
  environment.packages = [ (pkgs.callPackage ../pkgs/sole-rebuild.nix { }) ];
  system.stateVersion = lib.mkDefault "24.05";
}
