{ pkgs, module }:
let
  failedAssertions =
    settings:
    let
      evaluated = pkgs.nixos {
        imports = [ module ];
        boot.loader.grub.enable = false;
        fileSystems."/" = {
          device = "nodev";
          fsType = "tmpfs";
        };
        system.stateVersion = "26.05";
        services.marimohub = {
          enable = true;
          inherit settings;
        };
      };
    in
    map (a: a.message) (builtins.filter (a: !a.assertion) evaluated.config.assertions);

  cases = {
    valid = failedAssertions { MARIMOHUB_AUTH_BACKEND = "dev"; } == [ ];
    missingAuth = builtins.any (pkgs.lib.hasInfix "MARIMOHUB_AUTH_BACKEND must be set") (
      failedAssertions { }
    );
    leakedSecret = builtins.any (pkgs.lib.hasInfix "MARIMOHUB_AUTH_SESSION_SECRET") (failedAssertions {
      MARIMOHUB_AUTH_BACKEND = "dev";
      MARIMOHUB_AUTH_SESSION_SECRET = "in the store";
    });
  };
  failed = pkgs.lib.attrNames (pkgs.lib.filterAttrs (_: ok: !ok) cases);
in
assert pkgs.lib.assertMsg (failed == [ ]) "module assertion cases failed: ${toString failed}";
pkgs.emptyFile
