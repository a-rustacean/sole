{ writeShellApplication, python3, nix, apksigner, findutils, gnused }:

writeShellApplication {
  name = "downloader";
  runtimeInputs = [
    (python3.withPackages (packages: [ packages.pyaxmlparser ]))
    nix
    apksigner
    findutils
    gnused
  ];
  text = ''
    exec python3 ${../scripts/downloader.py} "$@"
  '';
}
