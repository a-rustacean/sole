# Morphe in Sole

Morphe runs a patch engine against a local Android APK. A patch bundle (`.mpp`) contains executable JVM classes and metadata describing the packages and versions it supports. The engine inspects the APK, resolves selected patches and their dependencies, edits DEX bytecode or resources, and rebuilds the APK. Morphe Desktop can also merge supported split APK bundles, sign the result, and install it through ADB. Morphe Manager uses the engine in an Android-specific JVM process. [Morphe Patcher](https://github.com/MorpheApp/morphe-patcher) · [Morphe Desktop](https://github.com/MorpheApp/morphe-desktop/tree/v2.8.0) · [Morphe JVM](https://github.com/MorpheApp/morphe-jvm)

Sole packages the upstream headless CLI with Nixpkgs' OpenJDK. Inside Sole it runs in the Linux environment under PRoot. The package pins the JAR by SHA-256 and keeps Morphe's caches and runtime signing keys under `$XDG_DATA_HOME/morphe` or `~/.local/share/morphe`. The CLI can check for upstream updates when patching. Update the installed package through Nix.

## Run in Sole

From a checkout, run `nix run path:.#morphe -- --help` or install the command with `nix profile install path:.#morphe`. To bundle Morphe in a new Sole flavor, add this setting to its `mkSole` module list.

```nix
{
  programs.morphe.enable = true;
}
```

Use an APK you are authorized to modify and a patch bundle from a source you trust. Loading an MPP runs code with your permissions. A local example uses a patch called `Set marker` for an app you own.

```sh
morphe list-patches -p ./my-patches.mpp
morphe patch -p ./my-patches.mpp -e 'Set marker' --exclusive \
  --out ./patched.apk ./my-app.apk
```

The runtime command can sign its output with a local keystore. Android's package installer remains responsible for installing the APK, including checking whether an existing installation accepts its signing key. The CLI can finish patching with local inputs offline once Nix has installed the package and its closure.

## Build an unsigned APK with Nix

In a consumer flake, call `sole.lib.mkPatchedApk` with your builder's `pkgs`, a local APK, and local patch bundles.

```nix
sole.lib.mkPatchedApk {
  inherit pkgs;
  name = "my-app-patched";
  apk = ./my-app.apk;
  bundles = [{
    file = ./my-patches.mpp;
    enable = [ "Set marker" ];
  }];
  clonePackageId = "com.example.myapp.sole"; # optional
  # optionsFile = ./options.json;
}
```

The derivation applies patches explicitly enabled by name or in the options file and lets Morphe resolve their dependencies. By default it also enables Morphe's `GmsCore support` patch when the bundle provides it, so patched apps talk to microG instead of Google Play Services. Set `gmsCoreSupport = false` or include `GmsCore support` in a bundle's `disable` list to opt out. When `GmsCore support` or `Clone app` is active and `clonePackageId` is set, Sole passes the package ID to Morphe's `Clone app` patch; when Morphe cloning is not active, it uses its bundled `Sole clone` fallback. The output is `result/patched.apk`. Sign it as a separate step with your own key. Nix build inputs and outputs can be visible to other local users and shared binary caches, so keep private APKs and patch bundles in the runtime CLI workflow when they should stay out of the store.

## Configure patch jobs in Sole

An app's key matches its entry under `apps` in the downloader lock. The `version` must match that entry. A patch name set to `true` enables it and `false` disables it. Set `apps.<name>.enable = false` to omit the job.

```nix
{
  programs.morphe = {
    enable = true;

    apps.youtube = {
      enable = true;
      version = "21.23.492";
      patches = {
        "Hide ads" = true;
        "SponsorBlock" = true;
        "Return YouTube Dislike" = true;
      };
    };
  };
}
```

By default the shorthand uses the bundled `apks.lock.json` and the `official` patch source. Override `lockFile` and set `apps.<name>.source` to select a different entry under `sources`. For several sources, use the per-source `bundles` selection. Set `optionsFile` to a Morphe JSON file for individual patch settings. Each app also has `gmsCoreSupport = true` by default, which automatically adds `GmsCore support` when the patch bundle supports it; set it to `false` to keep the original Google Play Services integration, or set `patches."GmsCore support" = false`, which also triggers the `Sole clone` fallback described below.

Set `apps.<name>.apk` and `sources.<name>.file` to supply local files directly. A flavor built with `sole.lib.mkSole` exposes the jobs as `flavor.morpheApks`, with one unsigned APK derivation per enabled app. Expose a job under `packages.aarch64-linux` to build it from Sole.

## Switch and install from Sole

Expose your flavor as `nixOnDroidConfigurations.default` and run the switch from its matching Sole app.

```sh
sole-rebuild switch --flake /path/to/flake
```

Use `#name` to select another configuration. The command evaluates a snapshot of the locked flake, fetches originals for its enabled Morphe jobs, then builds and signs all patched APKs before activating the generation. Add `--file youtube=/path/to/original.apk` or `--inbox /path/to/downloads` to import local copies. Add `--browser` to enable the downloader's browser fallback.

Android opens an installer for each signed APK. For this handoff, enable `allow-external-apps = true` in `~/.termux/termux.properties` and reload Sole's settings. Android may also ask you to allow installs from Sole. Return to the terminal after each dialog and confirm the result so Sole can continue. A compatible update uses the same package ID and signing key. Sole keeps the signing key under `${XDG_STATE_HOME:-$HOME/.local/state}/sole/signing` and the signed APKs under the adjacent `apks` directory. Use `--no-install` to switch and save the signed APKs for later.

The default patched package IDs are `com.google.android.youtube.sole` and `com.google.android.apps.youtube.music.sole`. Set `apps.<name>.clonePackageId` to choose another ID or set it to `null` to omit Sole's explicit clone package. With Morphe's `GmsCore support` active, Sole passes a non-null ID to Morphe's `Clone app` patch; Morphe renames the package and, for YouTube and YouTube Music, its GmsCore manifest transformations namespace the custom permissions and content provider authorities. The bundled `Sole clone` patch is only a fallback when Morphe cloning is not active, for example when `gmsCoreSupport = false`; it renames permissions, authorities, and hardcoded bytecode strings itself. When `clonePackageId = null` and GmsCore support is active, Morphe's fallback clone package names (`app.morphe.android.youtube` and `app.morphe.android.apps.youtube.music`) are used. Set both `clonePackageId = null` and `gmsCoreSupport = false` to keep the original package ID. Android keeps each clone’s own signing identity and the original permission protection levels.

## Downloader and default apps

[The default downloader config](../configurations/morphe/downloads.json) names YouTube 21.23.492 and YouTube Music 9.35.54 and pins Morphe's official v2.7.0 patch bundle. It also pins the Android publisher certificate fingerprints, including the certificates used on different Android API levels. The generated [apks.lock.json](../configurations/morphe/apks.lock.json) records the content hash and publisher fingerprints for each original. The [default Sole module](../configurations/morphe/default.nix) selects the three YouTube patches above plus `GmsCore support`, and `Theme` plus `GmsCore support` for YouTube Music, with `.sole` clone package IDs. The resulting APKs target `app.revanced.android.gms`. Import it as `sole.lib.morpheDefaults` or build the two Linux flake packages directly.

The downloader supports these source types.

| Source type | Fields | Behavior |
| --- | --- | --- |
| `https` | `url`, optional `sha256` | Downloads a direct HTTPS file and records its SHA-256. If a hash was supplied, the file must match it. |
| `github-release` | `repo`, `tag`, `asset`, optional `sha256` | Resolves an exact release asset and checks any configured or published digest. |
| `apkmirror` | `page`, `sha256` | Follows the APK variant’s public download and confirmation links. |
| `apkpure` | `page`, `sha256`, app `versionCode` | Follows a standalone APK link for the package and build code on the exact APKPure version page. |
| `manual` | `page`, `sha256` | Records the listing page and published file hash. Import the exact file using `--file ID=PATH --seed`. |

For entries with `signerSha256`, downloader verifies the APK with Android's `apksigner`, checks the exact certificate set, and checks the package, version, and any pinned build code before writing the lock. Set these fingerprints from a trusted publisher or a known-good installation. In `downloads.json`, `source.fallbacks` lists providers to try in order after the primary source. The default lock records both providers and one content hash per app. [Morphe Helper protocol](https://github.com/MorpheApp/morphe-manager/blob/main/docs/apk-download-helper.md) · [YouTube APK](https://www.apkmirror.com/apk/google-inc/youtube/youtube-21-23-492-release/youtube-21-23-492-2-android-apk-download/) · [YouTube Music APK](https://www.apkmirror.com/apk/google-inc/youtube-music/youtube-music-9-35-54-release/youtube-music-9-35-54-8-android-apk-download/)

For existing pins, use `--seed-lock` to reuse the originals already in Nix or download them. Use `--app ID` to select individual jobs. Add `--browser` to open the listing if both providers fail, or supply a local APK with `--file ID=PATH`. When updating pins, run `downloader CONFIG LOCK --seed` to verify the inputs and regenerate the lock.

```sh
nix run path:.#downloader -- \
  --seed-lock configurations/morphe/apks.lock.json \
  --inbox "$HOME/Downloads" --browser

nix build path:.#morphe-youtube --out-link result-youtube
nix build path:.#morphe-youtube-music --out-link result-youtube-music
```

Omit `--browser` for unattended fetching. Publisher checks require the actual APK bytes. Each build produces an unsigned `patched.apk` for local signing and installation. In a custom `mkSole` configuration, allow the exact `youtube.apk` and `youtube-music.apk` inputs through your target Nixpkgs `allowUnfreePredicate`. The built-in jobs already allow them.

## Build with GitHub Actions

Run **Build Morphe APKs** to fetch the exact originals on the runner and build the unsigned APKs. The workflow checks each output's package ID and version, using the `clone-package-id` file when the build cloned the app, then uploads the unsigned APKs and checksums as the `morphe-unsigned` workflow artifact.

A consumer repository can call the same workflow. Expose `sole.packages.x86_64-linux.downloader` as `packages.x86_64-linux.downloader` in your flake and export your patch jobs alongside it. Pass your lock path and a map from its app IDs to those packages. Replace `SOLE_COMMIT` with the Sole commit you pin.

```yaml
name: Patch APKs
on: workflow_dispatch
jobs:
  patch:
    uses: a-rustacean/sole/.github/workflows/morphe.yml@SOLE_COMMIT
    with:
      lock-file: configurations/morphe/apks.lock.json
      targets: '{"youtube":"morphe-youtube","youtube-music":"morphe-youtube-music"}'
```

If a provider blocks runner traffic or offers a different variant, set the optional `SOLE_MORPHE_INPUT_URLS` secret to a JSON object mapping the affected app IDs to signed HTTPS URLs for the exact locked bytes. To use that override locally, set the variable and run:

```sh
nix run path:.#downloader -- --seed-lock configurations/morphe/apks.lock.json
```
