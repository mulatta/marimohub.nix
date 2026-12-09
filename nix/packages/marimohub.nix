{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  fetchPnpmDeps,
  pnpmConfigHook,
  pnpm_10,
  nodejs-slim_24,
  makeWrapper,
  curl,
  nix-update-script,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "marimohub";
  version = "0.7.4";

  src = fetchFromGitHub {
    owner = "marimo-team";
    repo = "marimohub";
    tag = "v${finalAttrs.version}";
    hash = "sha256-5HjNFKzre9+5LTMz4mqBA4sQftCKvrTj35B7ntF5fmw=";
  };

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_10;
    fetcherVersion = 5;
    hash = "sha256-6eECvb1eQOt0bzFsr4lNurn2o64id1zZ42n51zpWFNY=";
  };

  __structuredAttrs = true;
  strictDeps = true;

  nativeBuildInputs = [
    pnpm_10
    pnpmConfigHook
    nodejs-slim_24
    makeWrapper
  ];

  buildPhase = ''
    runHook preBuild
    pnpm exec vp run --filter @marimo-hub/web --filter @marimo-hub/server build
    runHook postBuild
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    pnpm --filter @marimo-hub/server test
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/lib/marimohub $out/share/marimohub
    cp -r apps/server/dist $out/lib/marimohub/server
    cp -r packages/web/dist $out/share/marimohub/public
    makeWrapper ${lib.getExe nodejs-slim_24} $out/bin/marimohub \
      --add-flags $out/lib/marimohub/server/index.mjs \
      --set-default MARIMOHUB_STATIC_ROOT $out/share/marimohub/public \
      --set-default NODE_ENV production \
      --set MARIMOHUB_VERSION ${finalAttrs.version}
    runHook postInstall
  '';

  nativeInstallCheckInputs = [ curl ];
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    port=39217
    MARIMOHUB_STORAGE_BACKEND=fs \
    MARIMOHUB_STORAGE_FS_ROOT=$(mktemp -d) \
    MARIMOHUB_AUTH_BACKEND=dev \
    MARIMOHUB_COMPUTE_BACKEND=none \
    MARIMOHUB_BIND_HOST=127.0.0.1 \
    PORT=$port \
      $out/bin/marimohub > server.log 2>&1 &
    server=$!
    for _ in $(seq 60); do
      curl -sf -o /dev/null http://127.0.0.1:$port/ && break
      sleep 1
    done
    curl -sf http://127.0.0.1:$port/api/v1/capabilities | grep -F '"success":true'
    curl -sf -o /dev/null http://127.0.0.1:$port/
    grep -F '"service.version":"${finalAttrs.version}"' server.log
    kill $server
    runHook postInstallCheck
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Self-hostable platform for storing, managing, and running marimo notebooks";
    homepage = "https://github.com/marimo-team/marimohub";
    changelog = "https://github.com/marimo-team/marimohub/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.asl20;
    mainProgram = "marimohub";
    platforms = nodejs-slim_24.meta.platforms;
  };
})
