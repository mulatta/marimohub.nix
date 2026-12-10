{ pkgs }:
rec {
  tag = "sha-1f5d21097869d1e4e3e2c85cf455f9713fcacd21";
  ref = "ghcr.io/marimo-team/marimo-sandbox:${tag}";
  image = pkgs.dockerTools.pullImage {
    imageName = "ghcr.io/marimo-team/marimo-sandbox";
    imageDigest = "sha256:23870f773bd483befa35e42fab1372444efe4c04c4df36f83b090325c3148c4b";
    hash = "sha256-96R35QFclUffh4EuFvtgpnm1CtgCwCXFP2mgtztLaO0=";
    finalImageTag = tag;
    os = "linux";
    arch = "amd64";
  };
}
