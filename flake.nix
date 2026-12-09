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

      formatter = eachSystem (system: pkgsFor.${system}.treefmt.withConfig ./nix/treefmt.nix);

      devShells = eachSystem (system: {
        default = import ./nix/devshell.nix {
          inherit (pkgsFor.${system}) pkgs;
          formatter = formatter.${system};
        };
      });
    in
    {
      inherit devShells formatter;

      packages = eachSystem (system: {
        marimohub = pkgsFor.${system}.callPackage ./nix/packages/marimohub.nix { };
        mohub = pkgsFor.${system}.callPackage ./nix/packages/mohub.nix {
          inherit (self.packages.${system}) marimohub;
        };
      });

      checks = eachSystem (system: {
        devshell-default = devShells.${system}.default;
        formatting = formatter.${system}.check self;
      });
    };
}
