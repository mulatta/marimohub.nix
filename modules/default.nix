{ self }:
{
  default =
    { lib, pkgs, ... }:
    {
      imports = [ ./module.nix ];
      services.marimohub.package =
        lib.mkDefault
          self.packages.${pkgs.stdenv.hostPlatform.system}.marimohub;
    };
}
