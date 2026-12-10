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
    // lib.optionalAttrs (system == "x86_64-linux") {
      nixos-basic = import ../modules/tests/basic.nix {
        pkgs = pkgsFor.${system};
        module = self.nixosModules.default;
      };
      nixos-assertions = import ../modules/tests/assertions.nix {
        pkgs = pkgsFor.${system};
        module = self.nixosModules.default;
      };
      nixos-docker = import ../modules/tests/container.nix {
        pkgs = pkgsFor.${system};
        module = self.nixosModules.default;
        runtime = "docker";
      };
      nixos-podman = import ../modules/tests/container.nix {
        pkgs = pkgsFor.${system};
        module = self.nixosModules.default;
        runtime = "podman";
      };
      nixos-k3s = import ../modules/tests/k3s.nix {
        pkgs = pkgsFor.${system};
        module = self.nixosModules.default;
        inherit (self.packages.${system}) mohub;
      };
    }
  );
}
