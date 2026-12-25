{ config, lib, pkgs, ... }:

let
  inherit (lib) mkOption types;
  cfg = config.programs.morphe;
  id = types.strMatching "[a-zA-Z0-9][a-zA-Z0-9_-]*";
  inputFile = types.nullOr types.path;
  lockEntry = section: name:
    lock.${section}.${name} or (throw "Morphe downloader lock has no ${section}.${name} entry");
  lock =
    if cfg.lockFile == null then { }
    else
      let parsed = builtins.fromJSON (builtins.readFile cfg.lockFile);
      in assert lib.assertMsg ((parsed.schema or null) == 1) "Unsupported Morphe downloader lock schema";
      parsed;
  enabledApps = lib.filterAttrs (_: app: app.enable) cfg.apps;
  bundleSelections = app:
    let
      names = builtins.attrNames app.patches;
      selections = if app.bundles == [ ] then [{
        inherit (app) source;
        enable = builtins.filter (patch: app.patches.${patch}) names;
        disable = builtins.filter (patch: !app.patches.${patch}) names;
      }] else app.bundles;
    in
    if app.gmsCoreSupport then selections else map (selection: selection // {
      enable = builtins.filter (patch: patch != "GmsCore support") selection.enable;
      disable = lib.unique (selection.disable ++ [ "GmsCore support" ]);
    }) selections;
  appEntry = name: app:
    let entry = lockEntry "apps" name;
    in assert lib.assertMsg (app.version == null || app.version == (entry.version or null))
      "Morphe app ${name} requests ${app.version} but the lock pins ${toString (entry.version or null)}. Update the downloader config and lock.";
    entry;
  sourceEntry = name:
    cfg.sources.${name} or (throw "Morphe refers to unknown patch source ${name}");

  lockedFile = section: name:
    let
      entry = lockEntry section name;
      suffix = if section == "apps" then "apk" else "mpp";
      filename = "${name}.${suffix}";
      url = entry.url or null;
    in
    assert lib.assertMsg (entry.name == filename) "Unexpected Morphe lock filename for ${name}";
    assert lib.assertMsg (builtins.match "[a-f0-9]{64}" entry.sha256 != null) "Invalid Morphe lock SHA-256 for ${name}";
    if url == null then
      pkgs.requireFile {
        name = filename;
        sha256 = entry.sha256;
        message = ''
          Import the exact ${filename} from ${entry.page or "your configured source"}.
          Run downloader --seed-lock with your lockfile to fetch and verify the input.
        '';
      }
    else
      assert lib.assertMsg (lib.hasPrefix "https://" url) "Morphe lock requires an HTTPS URL for ${name}";
      pkgs.fetchurl { inherit url; name = filename; sha256 = entry.sha256; };

  bundleType = types.submodule {
    options = {
      source = mkOption {
        type = id;
        description = "Name under programs.morphe.sources.";
      };
      enable = mkOption {
        type = types.listOf types.nonEmptyStr;
        default = [ ];
        description = "Patch names to enable explicitly.";
      };
      disable = mkOption {
        type = types.listOf types.nonEmptyStr;
        default = [ ];
        description = "Patch names to exclude.";
      };
    };
  };

  mkApp = name: app:
    let
      selections = bundleSelections app;
    in
    assert lib.assertMsg (app.bundles == [ ] || app.patches == { })
      "Morphe app ${name} must select patches using either patches or bundles.";
    import ../lib/mk-patched-apk.nix {
      inherit pkgs;
      inherit (app) clonePackageId optionsFile gmsCoreSupport;
      morphe = cfg.package;
      name = "${name}-patched";
      apk = if app.apk != null then app.apk else builtins.seq (appEntry name app) (lockedFile "apps" name);
      bundles = map (selection: {
        inherit (selection) enable disable;
        file = let
          source = sourceEntry selection.source;
        in
        if source.file != null then source.file else lockedFile "patchSources" selection.source;
      }) selections;
    };
in
{
  options.programs.morphe = {
    enable = lib.mkEnableOption "Morphe's headless Android APK patcher";
    package = mkOption {
      type = types.package;
      default = pkgs.callPackage ../pkgs/morphe.nix { };
      defaultText = lib.literalExpression "pkgs.callPackage ../pkgs/morphe.nix { }";
      description = "Package providing the Morphe command.";
    };
    lockFile = mkOption {
      type = inputFile;
      default = ../configurations/morphe/apks.lock.json;
      description = "JSON lockfile produced by downloader for APKs and patch bundles.";
    };
    sources = mkOption {
      default = { official = { }; };
      type = types.attrsOf (types.submodule {
        options.file = mkOption {
          type = inputFile;
          default = null;
          description = "Local MPP file. If unset, use the matching patch source from the lock.";
        };
      });
      description = "Named Morphe patch sources.";
    };
    apps = mkOption {
      default = { };
      type = types.attrsOf (types.submodule {
        options = {
          enable = mkOption {
            type = types.bool;
            default = true;
            description = "Build this configured APK.";
          };
          version = mkOption {
            type = types.nullOr types.nonEmptyStr;
            default = null;
            description = "Required APK version from the downloader lock.";
          };
          source = mkOption {
            type = id;
            default = "official";
            description = "Patch source to use for the patches option.";
          };
          patches = mkOption {
            type = types.attrsOf types.bool;
            default = { };
            description = "Patch names explicitly enabled or disabled for the selected source.";
          };
          apk = mkOption {
            type = inputFile;
            default = null;
            description = "Local APK input. If unset, use the matching app from the lock.";
          };
          bundles = mkOption {
            type = types.listOf bundleType;
            default = [ ];
            description = "Patch sources and explicit patch selections.";
          };
          optionsFile = mkOption {
            type = inputFile;
            default = null;
            description = "Optional Morphe JSON patch options file.";
          };
          clonePackageId = mkOption {
            type = types.nullOr (types.strMatching "[a-zA-Z][a-zA-Z0-9_]*(\\.[a-zA-Z][a-zA-Z0-9_]*)+");
            default = null;
            description = "Separate Android package ID for the clone. Sole passes it to Morphe's Clone app patch when GmsCore support or Clone app is active, and uses its Sole clone fallback otherwise.";
          };
          gmsCoreSupport = mkOption {
            type = types.bool;
            default = true;
            description = "Automatically enable Morphe's GmsCore support patch so patched apps use microG instead of Google Play Services when the bundle provides it.";
          };
        };
      });
      description = "Named APK patch jobs for this Sole configuration.";
    };
    patchedApks = mkOption {
      type = types.attrsOf types.package;
      readOnly = true;
      description = "Unsigned patched APK derivations keyed by app name.";
    };
    rebuildPlan = mkOption {
      type = types.attrs;
      readOnly = true;
      description = "Enabled patch jobs and locked inputs for sole-rebuild.";
    };
  };

  config = {
    environment.packages = lib.mkIf cfg.enable [ cfg.package ];
    android-integration.termux-open.enable = lib.mkIf cfg.enable (lib.mkDefault true);
    programs.morphe.patchedApks = lib.mapAttrs mkApp enabledApps;
    programs.morphe.rebuildPlan = let
      apps = lib.optionalAttrs cfg.enable enabledApps;
      sources = lib.unique (lib.concatMap
        (app: map (bundle: bundle.source) (bundleSelections app)) (lib.attrValues apps));
    in {
      jobs = builtins.attrNames apps;
      inputs = {
        schema = 1;
        apps = lib.mapAttrs appEntry (lib.filterAttrs (_: app: app.apk == null) apps);
        patchSources = lib.genAttrs
          (builtins.filter (name: (sourceEntry name).file == null) sources)
          (lockEntry "patchSources");
      };
    };
  };
}
