{ config, lib, pkgs, ... }:

let
  inherit (lib) mkOption types;
  rgb = types.strMatching "#[0-9A-Fa-f]{6}";
  ciVersionCode = builtins.getEnv "SOLE_VERSION_CODE";
in
{
  options = {
    app = {
      name = mkOption {
        type = types.addCheck types.str (name: name != "" && builtins.match "[^[:cntrl:]]+" name != null);
        description = "App label displayed in Android and in the terminal interface.";
      };
      applicationId = mkOption {
        type = types.strMatching "[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+";
        description = "Android application ID that determines the app's data directory.";
      };
      icon = mkOption {
        type = types.path;
        description = "Raster launcher icon. A square PNG is recommended.";
      };
      versionName = mkOption {
        type = types.strMatching "[A-Za-z0-9][A-Za-z0-9.+_-]*";
        default = "0.1.0";
        description = "Android version label.";
      };
      versionCode = mkOption {
        type = types.ints.between 1 2100000000;
        default = if ciVersionCode == "" then 1 else lib.toInt ciVersionCode;
        defaultText = lib.literalExpression ''1 or the value of SOLE_VERSION_CODE in CI'';
        description = "Android upgrade version. Increase this for each published upgrade.";
      };
    };

    appearance = {
      theme = mkOption {
        type = types.enum [ "system" "dark" "light" ];
        description = "Default Android interface theme.";
      };
      accent = mkOption {
        type = rgb;
        description = "Android interface accent color in #RRGGBB format.";
      };
      font = {
        package = mkOption {
          type = types.nullOr types.package;
          description = "Package providing the terminal font. Set to null to use Android monospace.";
        };
        name = mkOption {
          type = types.nullOr types.nonEmptyStr;
          default = null;
          description = "Font family or filename stem. May be omitted when only one face matches.";
        };
        style = mkOption {
          type = types.nullOr types.nonEmptyStr;
          default = null;
          description = "Optional face style, such as Regular or Bold.";
        };
        size = mkOption {
          type = types.ints.between 4 48;
          description = "Default terminal font size in density-independent pixels.";
        };
      };
    };

    sole.testBuild = mkOption {
      type = types.bool;
      default = false;
      internal = true;
      description = "Build a debuggable APK for the emulator test.";
    };
  };

  config = {
    environment.sessionVariables.LOCALE_ARCHIVE = lib.mkForce
      "${pkgs.glibcLocales.override { locales = [ "en_US.UTF-8/UTF-8" ]; }}/lib/locale/locale-archive";
    environment.sessionVariables.LANG = lib.mkDefault "en_US.UTF-8";
    environment.etc = lib.genAttrs [ "passwd" "group" ] (name: {
      source = "/usr/lib/sole/${name}";
    });
  };
}
