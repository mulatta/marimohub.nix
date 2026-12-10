# marimohub.nix

Nix packages and a NixOS module for [marimohub](https://github.com/marimo-team/marimohub), a self-hostable hub for marimo notebooks. The flake builds the hub server and the `mohub` CLI from the upstream source at v0.7.4.

## Flake outputs

| Output | Contents |
| --- | --- |
| `packages.<system>.marimohub` | The hub server. `bin/marimohub` runs the bundled Node server and serves the web app. |
| `packages.<system>.mohub` | The `mohub` CLI, with man pages and bash, fish, nushell, and zsh completions. |
| `nixosModules.default` | `services.marimohub`, a systemd service for the hub. |
| `checks.<system>` | The packages, the dev shell, formatting, and on `x86_64-linux` the NixOS VM tests. |
| `herculesCI` | A daily nixbot effect that opens an update PR for a new marimohub release. |

`<system>` is `x86_64-linux`, `aarch64-linux`, or `aarch64-darwin`.

## Run the hub on NixOS

1. Add the flake to your inputs:

   ```nix
   inputs.marimohub.url = "github:mulatta/marimohub.nix";
   ```

2. Import the module and configure an auth backend. The hub refuses to start without one, so the module fails evaluation when `MARIMOHUB_AUTH_BACKEND` is unset.

   ```nix
   {
     imports = [ inputs.marimohub.nixosModules.default ];

     services.marimohub = {
       enable = true;
       settings = {
         MARIMOHUB_APP_BASE_URL = "https://hub.example.com";
         MARIMOHUB_AUTH_BACKEND = "oidc";
         MARIMOHUB_AUTH_OIDC_ISSUER = "https://accounts.example.com";
         MARIMOHUB_AUTH_OIDC_CLIENT_ID = "marimohub";
         MARIMOHUB_AUTH_OIDC_REDIRECT_URI = "https://hub.example.com/api/auth/callback";
         MARIMOHUB_AUTH_ALLOWED_EMAIL_DOMAINS = "example.com";
       };
       secretFiles = {
         MARIMOHUB_AUTH_OIDC_CLIENT_SECRET = "/run/secrets/marimohub-oidc-client-secret";
         MARIMOHUB_AUTH_SESSION_SECRET = "/run/secrets/marimohub-session-secret";
       };
     };
   }
   ```

3. Put a TLS reverse proxy in front of `127.0.0.1:3000`. The OIDC backend accepts only an `https` redirect URI. In `proxy` exposure, the proxy must pass WebSocket upgrades through to the hub.

The settings are the hub's environment variables. The [upstream configuration reference](https://github.com/marimo-team/marimohub/blob/main/docs/configuration.md) lists them.

## Module options

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `enable` | bool | `false` | Run the hub as `marimohub.service`. |
| `package` | package | this flake's `marimohub` | The hub package. |
| `settings` | attrs of str, int, or bool | see below | Environment variables of the hub. Booleans become `true` or `false`. |
| `secretFiles` | attrs of absolute paths | `{ }` | Environment variables read from files outside the Nix store. The service gets each file as a systemd credential. |
| `environmentFiles` | list of absolute paths | `[ ]` | Files of `NAME=value` lines added to the service environment, such as a dotenv file from sops or agenix. |
| `kubeconfigFile` | absolute path or null | `null` | Kubeconfig for the `kubernetes` compute backend. The service gets it as a systemd credential and as `KUBECONFIG`. |
| `openFirewall` | bool | `false` | Open `settings.PORT` in the firewall. |

The module sets these `settings` with `mkDefault`:

| Variable | Value |
| --- | --- |
| `PORT` | `3000` |
| `MARIMOHUB_BIND_HOST` | `127.0.0.1` |
| `MARIMOHUB_STORAGE_BACKEND` | `fs` |
| `MARIMOHUB_STORAGE_FS_ROOT` | `/var/lib/marimohub/storage` |
| `MARIMOHUB_RUN_MAINTENANCE` | `true` |
| `HOME` | `/var/lib/marimohub` |

Evaluation fails when `settings` contains a variable that upstream marks as a secret, such as `MARIMOHUB_AUTH_SESSION_SECRET`. A value in `settings` lands in the world-readable Nix store. Pass these variables with `secretFiles` or `environmentFiles`.

The service runs with `DynamicUser`, keeps its state in `/var/lib/marimohub`, and waits up to 200 seconds for the hub to drain on stop, as upstream recommends.

## Run kernels on docker or podman

Upstream documents this layout for a single host. The hub runs on the host and starts each kernel as a container through the docker or podman CLI. The container publishes the kernel port on `127.0.0.1`, and the hub connects to it there.

1. Enable the container runtime on the host:

   ```nix
   virtualisation.docker.enable = true;
   ```

   For podman, set `virtualisation.podman.enable = true` instead. The module uses the rootful podman socket.

2. Select the backend with the same name:

   ```nix
   services.marimohub.settings = {
     MARIMOHUB_COMPUTE_BACKEND = "docker";
     MARIMOHUB_COMPUTE_IMAGE = "ghcr.io/marimo-team/marimo-sandbox:<tag>";
     MARIMOHUB_SANDBOX_EXPOSURE = "proxy";
     MARIMOHUB_SANDBOX_PROXY_ACK_UNTRUSTED = true;
     MARIMOHUB_SANDBOX_AUTH = "on";
   };
   ```

When the backend is `docker` or `podman` and that runtime is enabled, the module adds the runtime's CLI to the service `PATH`, adds the service to the socket group, and starts the hub after the daemon. For podman, it also sets `CONTAINER_HOST` to `unix:///run/podman/podman.sock`. To use a daemon on another host, leave the runtime disabled and set `path` and `DOCKER_HOST` or `CONTAINER_HOST` on `systemd.services.marimohub` yourself.

Access to the docker socket or the rootful podman socket is root on the host. A compromised hub controls the host. The kernels run as containers of the same daemon, so the daemon's settings decide how far a kernel is isolated from the host.

## Run kernels on Kubernetes

Upstream documents the `kubernetes` compute backend for a hub that runs inside the cluster. This module runs the hub on the host, outside the cluster, so the host has to provide what a Pod would get from the cluster.

1. Give the hub a kubeconfig for a ServiceAccount limited to the kernel namespace. Upstream's [RBAC example](https://github.com/marimo-team/marimohub/blob/main/examples/kubernetes/rbac.yaml) lists the permissions. Drop its `ingresses` rule when you use `proxy` exposure.
2. Set `kubeconfigFile` to that kubeconfig. The file must exist before `marimohub.service` starts.
3. Resolve `cluster.local` through the cluster DNS. In `proxy` exposure, the hub connects to each kernel at `mh-<id>.<namespace>.svc.cluster.local:2718`. On k3s, forward the domain to CoreDNS with dnsmasq and disable negative caching:

   ```nix
   services.dnsmasq = {
     enable = true;
     settings = {
       server = [ "/cluster.local/10.43.0.10" ];
       no-negcache = true;
     };
   };
   ```

4. Configure the backend:

   ```nix
   services.marimohub.settings = {
     MARIMOHUB_COMPUTE_BACKEND = "kubernetes";
     MARIMOHUB_COMPUTE_KUBERNETES_NAMESPACE = "marimo-kernels";
     MARIMOHUB_COMPUTE_IMAGE = "ghcr.io/marimo-team/marimo-sandbox:<tag>";
     MARIMOHUB_SANDBOX_EXPOSURE = "proxy";
     MARIMOHUB_SANDBOX_PROXY_ACK_UNTRUSTED = true;
     MARIMOHUB_SANDBOX_AUTH = "on";
   };
   ```

The host is inside the trust boundary of the kernels. Any process on the host can reach a kernel Service, and a kernel runs any code a notebook author writes. `MARIMOHUB_SANDBOX_AUTH = "on"` makes each kernel require a per-session token. To keep the namespace's default ServiceAccount token out of kernel Pods, point `MARIMOHUB_COMPUTE_KUBERNETES_POD_TEMPLATE_FILE` at a template with `automountServiceAccountToken: false`. If the pod network has to reach the API server through the host firewall, open only port 6443 on `cni0` instead of trusting the interface.

[`modules/tests/k3s.nix`](modules/tests/k3s.nix) is a complete working setup on single-node k3s.

## Changes to the upstream build

The `marimohub` package patches the source and sets environment defaults so that the `kubernetes` backend works:

- It imports `@kubernetes/client-node` statically. Upstream loads the package at runtime and expects you to install it yourself. The package bundles it instead, which adds about 9 MiB.
- It loads the kubeconfig with `loadFromDefault`. Upstream calls `loadFromCluster` first, which does not fail outside a cluster in client-node 1.4, so an off-cluster hub never reads `KUBECONFIG`. [marimo-team/marimohub#855](https://github.com/marimo-team/marimohub/pull/855) fixes this upstream.
- The wrapper sets `WS_NO_BUFFER_UTIL=1` and `WS_NO_UTF_8_VALIDATE=1`. Without them, the copy of `ws` in the bundled client-node calls a missing native addon and crashes the hub on the first Pod exec.

## Use the CLI

```console
$ nix run github:mulatta/marimohub.nix#mohub -- --base-url https://hub.example.com status
```

The package sets `MARIMOHUB_NO_UPDATE_CHECK=true`, because Nix manages the version.

## Update marimohub

The nixbot effect in [`checks/effects.nix`](checks/effects.nix) runs every day at 03:17. It updates both packages and opens a PR on the `update/marimohub` branch with the `dependencies` label.

To update by hand, run both commands. `mohub` takes its version and source from `marimohub`, so the second command refreshes its `cargoHash`:

```console
$ nix run nixpkgs#nix-update -- --flake marimohub
$ nix run nixpkgs#nix-update -- --flake --version skip mohub
```

The sandbox image in `modules/tests/k3s.nix` is pinned by digest. Neither the effect nor the commands above update it.

## Development

```console
$ nix develop
$ nix fmt
$ nix flake check
```

The NixOS VM tests run on `x86_64-linux` and need the `kvm` and `nixos-test` system features:

| Check | What it tests |
| --- | --- |
| `nixos-basic` | The service starts, `secretFiles`, `environmentFiles`, and `kubeconfigFile` reach the hub, and a project survives a restart. |
| `nixos-assertions` | Evaluation fails without an auth backend and with a secret in `settings`. |
| `nixos-docker` | The hub starts a kernel container on docker and runs code in it over MCP. |
| `nixos-podman` | The hub starts a kernel container on rootful podman and runs code in it over MCP. |
| `nixos-k3s` | The hub starts a kernel Pod on k3s, runs code in it over MCP, and `mohub` lists the session. |

The `nixos-docker`, `nixos-podman`, and `nixos-k3s` checks share a 724 MB sandbox image, which Nix downloads the first time it builds one of them.
