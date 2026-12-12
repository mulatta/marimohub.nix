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
  version = "0.7.5";

  src = fetchFromGitHub {
    owner = "marimo-team";
    repo = "marimohub";
    tag = "v${finalAttrs.version}";
    hash = "sha256-sY3YLGlD53n2u9H/DCI0nbbueQNP4Jza2ja1mItWBXo=";
  };

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_10;
    fetcherVersion = 5;
    hash = "sha256-btnA6Di0jPScSh1L5AC+7W9B4FTlWY2yjQcXyGbqYMQ=";
  };

  # The kubernetes backend loads client-node through a specifier built at
  # runtime so upstream's image can leave it out; the bundle already carries it.
  # client-node 1.4's loadFromCluster does not throw off-cluster, so the
  # fallback to KUBECONFIG never runs; loadFromDefault still ends in-cluster.
  # ws inside the bundled client-node gets the throwing stub that replaces
  # bufferutil and utf-8-validate as an empty module on a second require.
  postPatch = ''
    substituteInPlace packages/compute-kubernetes/src/client.ts \
      --replace-fail 'import(/* @vite-ignore */ moduleName)' "import('@kubernetes/client-node')" \
      --replace-fail 'kc.loadFromCluster();' 'kc.loadFromDefault();'
  '';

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
      --set-default WS_NO_BUFFER_UTIL 1 \
      --set-default WS_NO_UTF_8_VALIDATE 1 \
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

    printf 'apiVersion: v1\nkind: Config\nclusters: [{name: c, cluster: {server: "https://127.0.0.1:1"}}]\nusers: [{name: u, user: {token: t}}]\ncontexts: [{name: x, context: {cluster: c, user: u}}]\ncurrent-context: x\n' > kubeconfig
    MARIMOHUB_STORAGE_BACKEND=fs \
    MARIMOHUB_STORAGE_FS_ROOT=$(mktemp -d) \
    MARIMOHUB_AUTH_BACKEND=dev \
    MARIMOHUB_AUTH_SESSION_SECRET=0123456789abcdef0123456789abcdef \
    MARIMOHUB_COMPUTE_BACKEND=kubernetes \
    MARIMOHUB_SANDBOX_EXPOSURE=proxy \
    MARIMOHUB_SANDBOX_PROXY_ACK_UNTRUSTED=true \
    MARIMOHUB_BIND_HOST=127.0.0.1 \
    KUBECONFIG=$PWD/kubeconfig \
    PORT=$port \
      $out/bin/marimohub > k8s.log 2>&1 &
    server=$!
    for _ in $(seq 60); do
      curl -sf -o /dev/null http://127.0.0.1:$port/api/health && break
      sleep 1
    done
    api() { curl -s -H 'content-type: application/json' "$@"; }
    pid=$(api -d '{"name":"k8s","description":""}' http://127.0.0.1:$port/api/v1/projects | grep -o '"id":"proj-[0-9a-z]*"' | head -1 | cut -d'"' -f4)
    nid=$(api -d '{"title":"k8s","description":"","code":"import marimo\napp = marimo.App()\n"}' http://127.0.0.1:$port/api/v1/projects/$pid/notebooks | grep -o '"id":"nb-[0-9a-z]*"' | head -1 | cut -d'"' -f4)
    api -d '{}' http://127.0.0.1:$port/api/v1/projects/$pid/notebooks/$nid/sessions
    kill $server
    if grep -F "requires the '@kubernetes/client-node' package" k8s.log; then
      exit 1
    fi
    grep -F '127.0.0.1:1' k8s.log || { grep -F request_error k8s.log; exit 1; }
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
