{ lib, ... }:

let
  locked = builtins.fromJSON (builtins.readFile ./apks.lock.json);
in
{
  programs.morphe = {
    enable = lib.mkDefault true;
    lockFile = lib.mkDefault ./apks.lock.json;
    sources.official = { };

    apps = {
      youtube = {
        version = lib.mkDefault "21.23.492";
        clonePackageId = lib.mkDefault "${locked.apps.youtube.package}.sole";
        patches = {
          "Hide ads" = lib.mkDefault true;
          SponsorBlock = lib.mkDefault true;
          "Return YouTube Dislike" = lib.mkDefault true;
          "GmsCore support" = lib.mkDefault true;
        };
      };
      youtube-music = {
        version = lib.mkDefault "9.35.54";
        clonePackageId = lib.mkDefault "${locked.apps.youtube-music.package}.sole";
        patches = {
          Theme = lib.mkDefault true;
          "GmsCore support" = lib.mkDefault true;
        };
      };
    };
  };
}
