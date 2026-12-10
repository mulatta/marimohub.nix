{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.marimohub;

  inherit (lib)
    mkDefault
    mkEnableOption
    mkIf
    mkOption
    mkPackageOption
    types
    ;

  externalPath = types.pathWith {
    inStore = false;
    absolute = true;
  };

  # The variables upstream docs/configuration.md marks as secrets (v0.7.4).
  secretVariables = [
    "MARIMOHUB_AI_UPSTREAM_API_KEY"
    "MARIMOHUB_AUTH_OIDC_CLIENT_SECRET"
    "MARIMOHUB_AUTH_SESSION_SECRET"
    "MARIMOHUB_COMPUTE_COREWEAVE_API_KEY"
    "MARIMOHUB_COMPUTE_E2B_API_KEY"
    "MARIMOHUB_COMPUTE_FARGATE_AGENT_SECRET"
    "MARIMOHUB_COMPUTE_MODAL_TOKEN_ID"
    "MARIMOHUB_COMPUTE_MODAL_TOKEN_SECRET"
    "MARIMOHUB_COMPUTE_WANDB_API_KEY"
    "MARIMOHUB_METADATA_ADMIN_POSTGRES_URL"
    "MARIMOHUB_METADATA_POSTGRES_URL"
    "MARIMOHUB_NOTIFY_SLACK_WEBHOOK_URL"
    "MARIMOHUB_NOTIFY_SMTP_URL"
    "MARIMOHUB_NOTIFY_WEBHOOK_SECRET"
    "MARIMOHUB_NOTIFY_WEBHOOK_URL"
    "MARIMOHUB_SEARCH_EMBEDDING_API_KEY"
    "MARIMOHUB_SECRETS_AWS_ACCESS_KEY_ID"
    "MARIMOHUB_SECRETS_AWS_SECRET_ACCESS_KEY"
    "MARIMOHUB_SECRETS_KEK"
    "MARIMOHUB_SERVICE_ACCOUNTS"
    "MARIMOHUB_SOURCE_CONTROL_AZURE_DEVOPS_CLIENT_SECRET"
    "MARIMOHUB_SOURCE_CONTROL_GITHUB_APP_PRIVATE_KEY"
    "MARIMOHUB_SOURCE_CONTROL_GITHUB_CLIENT_SECRET"
    "MARIMOHUB_SOURCE_CONTROL_GITLAB_TOKEN"
    "MARIMOHUB_STORAGE_AZURE_CONNECTION_STRING"
    "MARIMOHUB_STORAGE_GCS_ACCESS_TOKEN"
    "MARIMOHUB_STORAGE_GCS_SA_KEY"
    "MARIMOHUB_STORAGE_S3_ACCESS_KEY_ID"
    "MARIMOHUB_STORAGE_S3_SECRET_ACCESS_KEY"
    "MARIMOHUB_WIF_SIGNING_KEY"
  ];

  leakedSecrets = lib.intersectLists secretVariables (lib.attrNames cfg.settings);

  containerRuntimes = {
    docker = {
      enable = config.virtualisation.docker.enable;
      inherit (config.virtualisation.docker) package;
      unit = "docker.service";
      environment = { };
    };
    podman = {
      enable = config.virtualisation.podman.enable;
      inherit (config.virtualisation.podman) package;
      unit = "podman.socket";
      environment.CONTAINER_HOST = "unix:///run/podman/podman.sock";
    };
  };

  containerRuntime =
    let
      name = toString (cfg.settings.MARIMOHUB_COMPUTE_BACKEND or "");
      runtime = containerRuntimes.${name} or null;
    in
    if runtime != null && runtime.enable then runtime // { group = name; } else null;

  loadSecrets = pkgs.writeShellScript "marimohub-start" ''
    set -eu
    ${lib.concatMapStrings (name: ''
      ${name}=$(< "$CREDENTIALS_DIRECTORY/${name}")
      export ${name}
    '') (lib.attrNames cfg.secretFiles)}
    exec ${lib.getExe cfg.package}
  '';
in
{
  options.services.marimohub = {
    enable = mkEnableOption "marimohub, a hub for marimo notebooks";

    package = mkPackageOption pkgs "marimohub" { };

    settings = mkOption {
      type = types.submodule {
        freeformType = types.attrsOf (
          types.oneOf [
            types.str
            types.int
            types.bool
          ]
        );
      };
      default = { };
      example = {
        MARIMOHUB_AUTH_BACKEND = "oidc";
        MARIMOHUB_AUTH_OIDC_ISSUER = "https://id.example.org";
        MARIMOHUB_COMPUTE_BACKEND = "kubernetes";
      };
      description = ''
        Environment variables of the hub, see
        <https://github.com/marimo-team/marimohub/blob/main/docs/configuration.md>.
        `MARIMOHUB_AUTH_BACKEND` is required. Secrets go in
        {option}`services.marimohub.secretFiles` or
        {option}`services.marimohub.environmentFiles`, never here.

        When `MARIMOHUB_COMPUTE_BACKEND` is `docker` or `podman` and
        {option}`virtualisation.docker.enable` or
        {option}`virtualisation.podman.enable` is set, the service gets the
        runtime's CLI and its socket group. Access to that socket is root on
        the host.
      '';
    };

    secretFiles = mkOption {
      type = types.attrsOf externalPath;
      default = { };
      example = {
        MARIMOHUB_AUTH_SESSION_SECRET = "/run/secrets/marimohub-session-secret";
      };
      description = ''
        Environment variables read from files outside the Nix store, passed
        to the service as systemd credentials.
      '';
    };

    environmentFiles = mkOption {
      type = types.listOf externalPath;
      default = [ ];
      description = ''
        Files of `NAME=value` lines added to the service environment, for
        secrets kept together in one dotenv file.
      '';
    };

    kubeconfigFile = mkOption {
      type = types.nullOr externalPath;
      default = null;
      description = ''
        Kubeconfig for the `kubernetes` compute backend, passed to the
        service as a systemd credential.
      '';
    };

    openFirewall = mkOption {
      type = types.bool;
      default = false;
      description = "Open the hub's `PORT` in the firewall.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.settings ? MARIMOHUB_AUTH_BACKEND;
        message = "services.marimohub.settings.MARIMOHUB_AUTH_BACKEND must be set; marimohub has no default.";
      }
      {
        assertion = leakedSecrets == [ ];
        message = "services.marimohub.settings would put secrets in the Nix store: ${lib.concatStringsSep ", " leakedSecrets}. Use services.marimohub.secretFiles.";
      }
    ];

    services.marimohub.settings = {
      PORT = mkDefault 3000;
      MARIMOHUB_BIND_HOST = mkDefault "127.0.0.1";
      MARIMOHUB_STORAGE_BACKEND = mkDefault "fs";
      MARIMOHUB_STORAGE_FS_ROOT = mkDefault "/var/lib/marimohub/storage";
      MARIMOHUB_RUN_MAINTENANCE = mkDefault true;
      HOME = mkDefault "/var/lib/marimohub";
    };

    networking.firewall.allowedTCPPorts = mkIf cfg.openFirewall [ cfg.settings.PORT ];

    systemd.services.marimohub = {
      description = "marimohub";
      wantedBy = [ "multi-user.target" ];
      wants = [
        "network-online.target"
      ]
      ++ lib.optional (containerRuntime != null) containerRuntime.unit;
      after = [
        "network-online.target"
      ]
      ++ lib.optional (containerRuntime != null) containerRuntime.unit;
      path = lib.optional (containerRuntime != null) containerRuntime.package;
      environment =
        lib.optionalAttrs (containerRuntime != null) containerRuntime.environment
        // lib.mapAttrs (
          _: value: if lib.isBool value then lib.boolToString value else toString value
        ) cfg.settings
        // lib.optionalAttrs (cfg.kubeconfigFile != null) { KUBECONFIG = "%d/kubeconfig"; };
      serviceConfig = {
        ExecStart = if cfg.secretFiles == { } then lib.getExe cfg.package else loadSecrets;
        EnvironmentFile = cfg.environmentFiles;
        LoadCredential =
          lib.mapAttrsToList (name: path: "${name}:${path}") cfg.secretFiles
          ++ lib.optional (cfg.kubeconfigFile != null) "kubeconfig:${cfg.kubeconfigFile}";
        Restart = "on-failure";
        # upstream docs/operations.md: the drain budget of an API and maintenance process.
        TimeoutStopSec = 200;

        DynamicUser = true;
        SupplementaryGroups = lib.optional (containerRuntime != null) containerRuntime.group;
        StateDirectory = "marimohub";
        StateDirectoryMode = "0700";
        WorkingDirectory = "/var/lib/marimohub";
        UMask = "0077";

        CapabilityBoundingSet = "";
        LockPersonality = true;
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        PrivateUsers = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectProc = "invisible";
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
        ];
      };
    };
  };
}
