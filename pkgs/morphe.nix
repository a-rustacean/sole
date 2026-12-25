{
  lib,
  stdenvNoCC,
  fetchurl,
  jre_headless,
  runtimeShell,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "morphe";
  version = "2.8.0";

  src = fetchurl {
    url = "https://github.com/MorpheApp/morphe-desktop/releases/download/v${finalAttrs.version}/morphe-desktop-${finalAttrs.version}-all.jar";
    hash = "sha256-dVU6k+j+jhIDKg4M4RKRkais1ugZg2LkPcJhEhTl6tA=";
  };

  dontUnpack = true;

  installPhase = ''
    runHook preInstall
    install -Dm644 "$src" "$out/share/morphe/morphe.jar"
    mkdir -p "$out/bin"
    cat > "$out/bin/morphe" <<'SH'
    #!${runtimeShell}
    set -eu
    umask 077
    export MORPHE_DATA_DIR="''${MORPHE_DATA_DIR:-''${XDG_DATA_HOME:-$HOME/.local/share}/morphe}"
    if [ "$#" -eq 0 ]; then
      set -- --help
    fi
    exec ${jre_headless}/bin/java -Djava.awt.headless=true -jar "@jar@" "$@"
    SH
    substituteInPlace "$out/bin/morphe" --replace-fail '@jar@' "$out/share/morphe/morphe.jar"
    chmod 0755 "$out/bin/morphe"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    export MORPHE_DATA_DIR="$TMPDIR/morphe-data"
    "$out/bin/morphe" --version | grep -F "${finalAttrs.version}"
    "$out/bin/morphe" --help | grep -F list-patches
    runHook postInstallCheck
  '';

  meta = {
    description = "Headless Morphe APK patcher using the upstream desktop engine";
    homepage = "https://morphe.software";
    license = lib.licenses.gpl3Only;
    mainProgram = "morphe";
    platforms = lib.platforms.linux ++ lib.platforms.darwin;
  };
})
