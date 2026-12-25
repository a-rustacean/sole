{ writeShellApplication, python3, nix }:

writeShellApplication {
  name = "sole-rebuild";
  runtimeInputs = [ python3 nix ];
  text = ''
    exec python3 ${../scripts/sole-rebuild.py} "$@"
  '';
}
