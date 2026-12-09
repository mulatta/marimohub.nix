{
  lib,
  stdenv,
  rustPlatform,
  marimohub,
  installShellFiles,
  makeBinaryWrapper,
  git,
  versionCheckHook,
}:
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "mohub";
  inherit (marimohub) version src;

  sourceRoot = "${finalAttrs.src.name}/apps/cli";

  cargoHash = "sha256-dN8XGUuaTptaZiMqhamwVOt0HfW2rq6t5iJ9iHALA1w=";

  __structuredAttrs = true;
  strictDeps = true;

  nativeBuildInputs = [
    installShellFiles
    makeBinaryWrapper
  ];

  nativeCheckInputs = [ git ];

  postBuild = lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
    cargo run -j "$NIX_BUILD_CORES" --offline --profile "$cargoBuildType" \
      --target ${stdenv.hostPlatform.rust.rustcTargetSpec} \
      --example generate-assets -- "$TMPDIR/assets"
  '';

  postInstall =
    lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
      installManPage "$TMPDIR"/assets/man/*.1
      installShellCompletion --cmd mohub \
        --bash "$TMPDIR/assets/completions/mohub.bash" \
        --fish "$TMPDIR/assets/completions/mohub.fish" \
        --nushell "$TMPDIR/assets/completions/mohub.nu" \
        --zsh "$TMPDIR/assets/completions/_mohub"
    ''
    + ''
      wrapProgram $out/bin/mohub --set-default MARIMOHUB_NO_UPDATE_CHECK true
    '';

  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = true;

  meta = {
    description = "Command-line client for marimohub";
    homepage = "https://github.com/marimo-team/marimohub";
    changelog = "https://github.com/marimo-team/marimohub/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.asl20;
    mainProgram = "mohub";
    platforms = lib.platforms.unix;
  };
})
