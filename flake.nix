{
  description = "marimohub for nix";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    {
      self,
      nixpkgs,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      inherit (nixpkgs) lib;

      eachSystem = lib.genAttrs systems;

      pkgsFor = eachSystem (system: import nixpkgs { inherit system; });

      formatter = eachSystem (system: pkgsFor.${system}.treefmt.withConfig ./treefmt.nix);

      devShells = eachSystem (system: {
        default = import ./devshell.nix {
          inherit (pkgsFor.${system}) pkgs;
          formatter = formatter.${system};
        };
      });

      ci = import ./checks {
        inherit
          self
          lib
          eachSystem
          pkgsFor
          ;
      };
    in
    {
      inherit devShells formatter;

      inherit (ci) checks herculesCI;

      nixosModules = import ./modules { inherit self; };

      packages = eachSystem (system: {
        marimohub = pkgsFor.${system}.callPackage ./packages/marimohub.nix { };
        mohub = pkgsFor.${system}.callPackage ./packages/mohub.nix {
          inherit (self.packages.${system}) marimohub;
        };
      });
    };
}
