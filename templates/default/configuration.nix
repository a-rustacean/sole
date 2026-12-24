{ pkgs, ... }:
{
  app = {
    name = "My Terminal";
    applicationId = "dev.example.myterminal";
    # icon = ./icon.png;
  };

  appearance = {
    accent = "#9ecbff";
    theme = "dark";
    font = {
      package = pkgs.nerd-fonts.fira-code;
      name = "FiraCodeNerdFontMono-Regular";
      size = 16;
    };
  };

  terminal.colors.background = "#151a20";
  environment.packages = with pkgs; [ git ripgrep ];
}
