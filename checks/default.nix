{
  self,
  lib,
  eachSystem,
  pkgsFor,
}:
{
  herculesCI = import ./effects.nix { pkgs = pkgsFor.x86_64-linux; };

  checks = eachSystem (
    system:
    lib.mapAttrs' (name: package: lib.nameValuePair "package-${name}" package) self.packages.${system}
    // {
      devshell-default = self.devShells.${system}.default;
      formatting = self.formatter.${system}.check self;
    }
  );
}
