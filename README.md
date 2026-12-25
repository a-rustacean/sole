# sole

sole is a Nix terminal for Android and a flake library for building your own Android flavor. The APK contains Nix, PRoot, the shell, the initial system configuration and the closure of your configured packages. On first launch, sole extracts the bundled environment into private storage and registers it with Nix. The initial shell can start in airplane mode. Later package installation may need a binary cache or access to source files.

## Build the official app

Use an x86_64 Linux host with Nix flakes enabled. ARM64 packages come from the Nix binary cache where available. To build any ARM64 dependencies from source, configure an aarch64 Linux builder or register an ARM64 QEMU binfmt handler and set `extra-platforms = aarch64-linux` in your Nix daemon configuration.

| Command | Android variant | Runtime input |
| --- | --- | --- |
| `nix build .#minimal-unstable` | Minimal ARM64 terminal | `nixos-unstable` |
| `nix build .#minimal-stable` | Minimal ARM64 terminal | `nixos-26.11` |
| `nix build .#full-unstable` | ARM64 terminal with Morphe and downloader | `nixos-unstable` |
| `nix build .#full-stable` | ARM64 terminal with Morphe and downloader | `nixos-26.11` |
| `nix build .#bootstrap` | Bundled environment ZIP only | `nixos-unstable` |
| `nix build .#smoke` | Debuggable x86_64 APK for the emulator | `nixos-unstable` |

The official release APKs use the same signing key across commits. The release certificate has SHA-256 fingerprint `EA:50:C9:FB:31:74:54:99:35:62:82:6A:5B:EE:40:0E:AB:53:52:26:62:9C:9A:E3:E6:5B:ED:A2:47:57:55:22`. The four builds use distinct application IDs and can run side by side. The minimal builds keep the existing Android IDs, and `nix build`, `.#unstable` and `.#stable` continue to select minimal builds.

The local release build writes an unsigned APK and a checksum to `result/`. Sign it with an Android release key before sideloading. All four builds enable `nix-command` and `flakes` through `/etc/nix/nix.conf`.

## Build a flavor

Initialize your own flake with `nix flake init -t github:a-rustacean/sole`. The template includes a configuration and GitHub Actions caller. Change the name and choose a unique application ID before publishing.

```nix
packages.x86_64-linux.default = (sole.lib.mkSole {
  modules = [
    ({ pkgs, ... }: {
      app = {
        name = "My Terminal";
        applicationId = "dev.example.myterminal";
        icon = ./icon.png;
      };

      appearance = {
        theme = "dark";
        accent = "#9ecbff";
        font = {
          package = pkgs.nerd-fonts.fira-code;
          name = "FiraCodeNerdFontMono-Regular";
          size = 16;
        };
      };

      terminal.colors = {
        background = "#151a20";
        foreground = "#e8eaf0";
        cursor = "#9ecbff";
      };

      environment.packages = with pkgs; [ git ripgrep ];
    })
  ];
}).apk;
```

The builder returns the unsigned APK as `.apk`. It also exposes `bootstrap`, `config`, `options`, `activationPackage` and `signingTools`. Module `pkgs` contains packages for the device. Pass `nixpkgs` and a matching `homeManager` flake input to select a different runtime revision. `targetSystem` defaults to `aarch64-linux` and also accepts `x86_64-linux`.

| Option | Behavior |
| --- | --- |
| `app.name`, `app.applicationId`, `app.icon` | Android identity and launcher image |
| `app.versionName`, `app.versionCode` | Version label and Android upgrade order |
| `appearance.theme`, `appearance.accent` | Interface theme and accent |
| `appearance.font.package`, `name`, `style`, `size` | Font package, face selection and initial terminal font size |
| `terminal.colors` | Terminal background, foreground, cursor and `color0` through `color15` |
| `environment.packages`, `user.shell`, `nix.extraOptions` | Initial packages, login shell and Nix configuration |

Sole looks for TTF and OTF files in the font package. `appearance.font.name` can match a filename stem or family name. Set `appearance.font.style` if the family has multiple styles, and use the filename stem to distinguish mono or other variants. A package with a single matching face needs no name. Set `appearance.font.package = null` to use Android's monospace font.

An existing app installation keeps its home directory and activated Nix generation when you upgrade the APK. APK theme and resource defaults update with the app. Nix environment changes from a new bundle apply on a fresh install, or you can run `sole-rebuild switch --flake /path/to/config` with a consumer flake that exposes the same flavor as `nixOnDroidConfigurations.default`. Subsequent switches may need network access. You can change terminal colors and font on-device using the upstream `terminal.colors` and `terminal.font` modules and reloading terminal settings.

## GitHub releases

The workflow builds on pushes and pull requests and publishes a signed release per commit landed on the default branch. A push containing multiple commits builds each revision in the push range. Only the push tip is tested in the Android emulator. A first push to a new default branch builds its tip. Releases are tagged `sole-<full commit SHA>` and include all four ARM64 APKs and `SHA256SUMS`.

Configure these repository Actions secrets before the first release. Use an enduring release key so Android can install updates over existing copies.

| Secret | Value |
| --- | --- |
| `APK_KEYSTORE_BASE64` | Base64 encoding of the release keystore |
| `APK_KEYSTORE_PASSWORD` | Keystore password |
| `APK_KEY_ALIAS` | Alias for the signing key |
| `APK_KEY_PASSWORD` | Signing key password |

The weekly runtime update workflow opens a pull request for new locked inputs. Enable the repository Actions setting that allows workflows to create pull requests if you want these updates.

The reusable workflow takes a JSON mapping from release asset stems to consumer flake package names. Its default version code comes from the commit count. If your release history can be rewritten, manage an increasing `app.versionCode` in your configuration. The signing job consumes unsigned artifacts and keeps the keystore out of Nix inputs.

## Upstream source

`upstream/android` is based on [nix-on-droid-app](https://github.com/nix-community/nix-on-droid-app/tree/e87b6091bffa7b6eafb1b59cc7824f5692441cd0). `upstream/nix-on-droid` is based on [nix-on-droid](https://github.com/nix-community/nix-on-droid/tree/3264519d7df25f82e716e83607acf5e61f89b1ea). Their authorship and licenses are in those directories.

## Licensing

Sole's original source is licensed under [GPL-3.0-only](LICENSE). The upstream Android and Nix-on-Droid files retain their existing licenses and notices. The GitHub avatar is used as sole's branding.

## Morphe APK patching

Run the pinned Morphe CLI inside Sole, bundle it in a flavor with `programs.morphe.enable`, or use `lib.mkPatchedApk` to build an unsigned patched APK from local inputs. [Morphe integration guide](docs/morphe.md)
