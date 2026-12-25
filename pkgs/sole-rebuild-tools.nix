{ callPackage, symlinkJoin, openssl, apksigner, findutils, gnused }:

symlinkJoin {
  name = "sole-rebuild-tools";
  paths = [ (callPackage ./downloader.nix { }) openssl.bin apksigner findutils gnused ];
}
