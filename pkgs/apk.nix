{
  lib, androidenv, jdk11_headless, callPackage, gradleGen, python3, runCommand, runtimeShell,
  buildGradlePackage, config, bootstrap, targetSystem,
}:

let
  source = lib.cleanSource ../upstream/android;
  buildToolsVersion = "33.0.2";
  android = androidenv.composeAndroidPackages {
    includeNDK = true;
    ndkVersions = [ "28.0.13004108" ];
    platformVersions = [ "30" ];
    buildToolsVersions = [ "30.0.3" buildToolsVersion ];
    includeEmulator = false;
    includeSystemImages = false;
  };
  sdk = "${android.androidsdk}/libexec/android-sdk";
  buildTools = "${sdk}/build-tools/${buildToolsVersion}";
  gradle = callPackage (gradleGen {
    version = "7.5";
    hash = "sha256-y4fyIsVYW9RoOK1Nt4RjpcXz0zbl4rmNx8DFhlJzUcI=";
    defaultJava = jdk11_headless;
  }) { };

  abi = { aarch64-linux = "arm64-v8a"; x86_64-linux = "x86_64"; }.${targetSystem};
  branding = builtins.toFile "sole-branding.json" (builtins.toJSON {
    inherit (config.app) name applicationId versionCode versionName;
    inherit (config.appearance) theme accent;
    font = { inherit (config.appearance.font) name style size; };
    inherit (config.terminal) colors;
    inherit abi;
  });
  fontPackage = if config.appearance.font.package == null then "" else
    toString (lib.getOutput "out" config.appearance.font.package);
in
{
  signingTools = runCommand "sole-apk-signing-tools" { } ''
    mkdir -p "$out/bin"
    ln -s "${buildTools}/zipalign" "$out/bin/zipalign"
    cat > "$out/bin/apksigner" <<'SCRIPT'
    #!${runtimeShell}
    exec ${jdk11_headless}/bin/java -jar ${buildTools}/lib/apksigner.jar "$@"
    SCRIPT
    chmod +x "$out/bin/apksigner"
  '';

  apk = (buildGradlePackage {
    pname = "sole-${abi}";
    version = config.app.versionName;
    src = source;
    lockFile = ../upstream/android/nix/gradle.lock;
    inherit gradle;
    buildJdk = jdk11_headless;

    ANDROID_HOME = sdk;
    ANDROID_SDK_ROOT = sdk;
    nativeBuildInputs = [ android.androidsdk (python3.withPackages (p: [ p.pillow ])) ];
    gradleBuildFlags = [ (if config.sole.testBuild then "assembleDebug" else "assembleRelease") ];

    postPatch = ''
      python3 ${../scripts/brand-android.py} ${branding} ${config.app.icon} ${lib.escapeShellArg fontPackage}
      install -Dm644 ${bootstrap}/environment.zip app/src/main/assets/environment.zip
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      mapfile -t apks < <(find app/build/outputs/apk -name '*.apk')
      if [[ "''${#apks[@]}" != 1 ]]; then
        echo "Expected exactly one APK" >&2
        exit 1
      fi
      cp "''${apks[0]}" "$out/sole-${abi}.apk"
      (cd "$out" && sha256sum "sole-${abi}.apk" > SHA256SUMS)
      runHook postInstall
    '';
  }).overrideAttrs (old: {
    gradleFlags = (old.gradleFlags or [ ]) ++ [
      "--offline"
      "--no-daemon"
      "-Dorg.gradle.project.android.aapt2FromMavenOverride=${buildTools}/aapt2"
    ];
  });
}
