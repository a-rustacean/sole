{
  description = "An Android terminal built with sole";

  inputs.sole.url = "github:a-rustacean/sole";

  outputs = { sole, ... }:
    let
      system = "x86_64-linux";
      flavor = sole.lib.mkSole {
        inherit system;
        modules = [ ./configuration.nix ];
      };
    in
    {
      packages.${system}.default = flavor.apk;
      nixOnDroidConfigurations.default = flavor;
    };
}
