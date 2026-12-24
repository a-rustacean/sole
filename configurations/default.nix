{ config, lib, pkgs, ... }:
{
  app = {
    name = lib.mkDefault "sole";
    applicationId = lib.mkDefault "io.github.arustacean.sole";
    icon = lib.mkDefault ../assets/avatar.png;
  };

  appearance = {
    theme = lib.mkDefault "dark";
    accent = lib.mkDefault "#cacaca";
    invertIcon = lib.mkDefault (config.app.icon == ../assets/avatar.png);
    font = lib.mkDefault "${pkgs.nerd-fonts.jetbrains-mono}/share/fonts/truetype/NerdFonts/JetBrainsMono/JetBrainsMonoNerdFontMono-Regular.ttf";
    fontSize = lib.mkDefault 14;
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
  system.stateVersion = lib.mkDefault "24.05";
}
