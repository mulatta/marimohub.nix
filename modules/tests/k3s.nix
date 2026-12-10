{
  pkgs,
  module,
  mohub,
}:
let
  sandboxTag = "sha-1f5d21097869d1e4e3e2c85cf455f9713fcacd21";

  sandboxImage = pkgs.dockerTools.pullImage {
    imageName = "ghcr.io/marimo-team/marimo-sandbox";
    imageDigest = "sha256:23870f773bd483befa35e42fab1372444efe4c04c4df36f83b090325c3148c4b";
    hash = "sha256-96R35QFclUffh4EuFvtgpnm1CtgCwCXFP2mgtztLaO0=";
    finalImageTag = sandboxTag;
    os = "linux";
    arch = "amd64";
  };

  kernelPod = pkgs.writeText "kernel-pod.json" (
    builtins.toJSON {
      apiVersion = "v1";
      kind = "Pod";
      spec = {
        automountServiceAccountToken = false;
        enableServiceLinks = false;
      };
    }
  );

  rbac = [
    {
      apiVersion = "v1";
      kind = "Namespace";
      metadata.name = "marimohub";
    }
    {
      apiVersion = "v1";
      kind = "Namespace";
      metadata.name = "marimo-kernels";
    }
    {
      apiVersion = "v1";
      kind = "ServiceAccount";
      metadata = {
        name = "marimohub";
        namespace = "marimohub";
      };
    }
    {
      apiVersion = "v1";
      kind = "Secret";
      type = "kubernetes.io/service-account-token";
      metadata = {
        name = "marimohub-token";
        namespace = "marimohub";
        annotations."kubernetes.io/service-account.name" = "marimohub";
      };
    }
    {
      apiVersion = "rbac.authorization.k8s.io/v1";
      kind = "Role";
      metadata = {
        name = "marimohub-kernel-manager";
        namespace = "marimo-kernels";
      };
      rules = [
        {
          apiGroups = [ "" ];
          resources = [ "pods" ];
          verbs = [
            "create"
            "get"
            "list"
            "watch"
            "delete"
          ];
        }
        {
          apiGroups = [ "" ];
          resources = [ "services" ];
          verbs = [
            "create"
            "get"
            "list"
            "watch"
            "update"
            "delete"
          ];
        }
        {
          apiGroups = [ "" ];
          resources = [ "pods/exec" ];
          verbs = [
            "create"
            "get"
          ];
        }
        {
          apiGroups = [ "" ];
          resources = [ "pods/log" ];
          verbs = [ "get" ];
        }
      ];
    }
    {
      apiVersion = "rbac.authorization.k8s.io/v1";
      kind = "RoleBinding";
      metadata = {
        name = "marimohub-kernel-manager";
        namespace = "marimo-kernels";
      };
      roleRef = {
        apiGroup = "rbac.authorization.k8s.io";
        kind = "Role";
        name = "marimohub-kernel-manager";
      };
      subjects = [
        {
          kind = "ServiceAccount";
          name = "marimohub";
          namespace = "marimohub";
        }
      ];
    }
  ];

  writeKubeconfig = pkgs.writeShellScript "write-marimohub-kubeconfig" ''
    set -euo pipefail
    secret() {
      k3s kubectl -n marimohub get secret marimohub-token -o "jsonpath={.data.$1}"
    }
    token=$(secret token | base64 -d)
    ca=$(secret 'ca\.crt')
    install -m 0600 /dev/null /run/marimohub-kubeconfig
    cat > /run/marimohub-kubeconfig <<EOF
    apiVersion: v1
    kind: Config
    clusters:
      - name: k3s
        cluster:
          server: https://127.0.0.1:6443
          certificate-authority-data: $ca
    users:
      - name: marimohub
        user:
          token: $token
    contexts:
      - name: marimohub
        context:
          cluster: k3s
          user: marimohub
    current-context: marimohub
    EOF
  '';
in
pkgs.testers.runNixOSTest {
  name = "marimohub-k3s";

  nodes.machine =
    { lib, ... }:
    {
      imports = [ module ];

      virtualisation = {
        memorySize = 4096;
        cores = 4;
        diskSize = 12288;
      };

      services.k3s = {
        enable = true;
        role = "server";
        disable = [
          "local-storage"
          "metrics-server"
          "servicelb"
          "traefik"
        ];
        images = [
          pkgs.k3s.airgap-images
          sandboxImage
        ];
        extraFlags = [ "--resolv-conf=/etc/k3s-resolv.conf" ];
        manifests.marimohub.content = rbac;
      };

      # CoreDNS forwards to the node's resolver; an unroutable one keeps it from
      # looping back through dnsmasq.
      environment.etc."k3s-resolv.conf".text = "nameserver 192.0.2.1\n";

      # Pods reach the API server through the node; nothing else on the host.
      networking.firewall.interfaces.cni0.allowedTCPPorts = [ 6443 ];

      services.dnsmasq = {
        enable = true;
        settings = {
          no-resolv = true;
          no-negcache = true;
          server = [ "/cluster.local/10.43.0.10" ];
        };
      };

      environment.etc."marimohub/session-secret".text = "0123456789abcdef0123456789abcdef";
      environment.systemPackages = [ mohub ];

      services.marimohub = {
        enable = true;
        settings = {
          MARIMOHUB_AUTH_BACKEND = "dev";
          MARIMOHUB_APP_BASE_URL = "http://127.0.0.1:3000";
          MARIMOHUB_MCP = "on";
          MARIMOHUB_MCP_MANUAL_TOKENS = "on";
          MARIMOHUB_COMPUTE_BACKEND = "kubernetes";
          MARIMOHUB_COMPUTE_IMAGE = "ghcr.io/marimo-team/marimo-sandbox:${sandboxTag}";
          MARIMOHUB_COMPUTE_KUBERNETES_NAMESPACE = "marimo-kernels";
          MARIMOHUB_COMPUTE_KUBERNETES_IMAGE_PULL_POLICY = "Never";
          MARIMOHUB_COMPUTE_KUBERNETES_POD_TEMPLATE_FILE = "${kernelPod}";
          MARIMOHUB_SANDBOX_EXPOSURE = "proxy";
          MARIMOHUB_SANDBOX_PROXY_ACK_UNTRUSTED = true;
          MARIMOHUB_SANDBOX_AUTH = "on";
        };
        secretFiles.MARIMOHUB_AUTH_SESSION_SECRET = "/etc/marimohub/session-secret";
        kubeconfigFile = "/run/marimohub-kubeconfig";
      };
      systemd.services.marimohub.wantedBy = lib.mkForce [ ];
    };

  testScript = ''
    import json
    import time

    hub = "http://127.0.0.1:3000"

    def api(path, body):
        out = machine.succeed(
            f"curl -sf -H 'content-type: application/json' -d '{json.dumps(body)}' {hub}{path}"
        )
        return json.loads(out)["data"]

    def mcp(token, tool, arguments):
        request = {"jsonrpc": "2.0", "id": 1, "method": "tools/call",
                   "params": {"name": tool, "arguments": arguments}}
        out = machine.succeed(
            f"curl -sf -X POST {hub}/mcp -H 'Authorization: Bearer {token}' "
            "-H 'content-type: application/json' -H 'accept: application/json, text/event-stream' "
            f"-d '{json.dumps(request)}'"
        )
        data = [line[len("data: "):] for line in out.splitlines() if line.startswith("data: ")]
        result = json.loads(data[-1])["result"]
        assert not result.get("isError"), result
        return result

    def kubectl(args):
        return machine.succeed(f"k3s kubectl {args}")

    machine.wait_for_unit("k3s.service")
    machine.wait_until_succeeds("k3s kubectl get node machine | grep -w Ready", timeout=300)
    machine.wait_until_succeeds("k3s kubectl -n kube-system rollout status deploy/coredns --timeout=10s", timeout=300)
    machine.wait_until_succeeds("k3s kubectl -n marimohub get secret marimohub-token -o jsonpath='{.data.token}' | grep -q .", timeout=120)

    with subtest("the hub's service account is confined to the kernel namespace"):
        machine.succeed("${writeKubeconfig}")
        as_hub = "k3s kubectl --kubeconfig /run/marimohub-kubeconfig auth can-i"
        machine.succeed(f"{as_hub} create pods -n marimo-kernels")
        machine.fail(f"{as_hub} create pods -n default")
        machine.fail(f"{as_hub} get secrets -n marimo-kernels")

    machine.systemctl("start marimohub.service")
    machine.wait_until_succeeds(f"curl -sf {hub}/api/health", timeout=60)

    project = api("/api/v1/projects", {"name": "k3s", "description": ""})["id"]
    notebook = api(
        f"/api/v1/projects/{project}/notebooks",
        {"title": "k3s", "description": "", "code": "import marimo\napp = marimo.App()\n"},
    )["id"]
    token = api(
        "/api/v1/me/tokens/mcp",
        {"name": "vm", "expires_in_days": 1, "grant": {"actions": "*", "projects": "*"}},
    )["token"]

    with subtest("a session starts a kernel pod"):
        started = time.monotonic()
        for _ in range(3):
            content = mcp(token, "start_session", {"project": project, "notebook": notebook, "wait_seconds": 120})["structuredContent"]
            print(f"start_session after {time.monotonic() - started:.1f}s: {json.dumps(content)}")
            if content["execution"]["ready"]:
                break
        assert content["execution"]["ready"], content
        session_id = content["session_id"]
        pod = kubectl("-n marimo-kernels get pods -l app.kubernetes.io/managed-by=marimohub -o jsonpath='{.items[0].metadata.name}'").strip()
        kubectl(f"-n marimo-kernels wait --for=condition=Ready pod/{pod} --timeout=10s")

    with subtest("the kernel runs code"):
        started = time.monotonic()
        result = mcp(token, "execute_code", {"project": project, "session_id": session_id, "code": "print(1 + 1)"})
        print(f"execute_code returned after {time.monotonic() - started:.1f}s: {json.dumps(result)}")
        text = "\n".join(c["text"] for c in result["content"] if c["type"] == "text")
        assert "2" in text.split(), text

    with subtest("the kernel pod is locked down"):
        machine.fail(f"k3s kubectl -n marimo-kernels exec {pod} -- test -e /var/run/secrets/kubernetes.io/serviceaccount/token")
        cmdlines = kubectl(f"-n marimo-kernels exec {pod} -- sh -c 'cat /proc/[0-9]*/cmdline'")
        assert "--token-password-file" in cmdlines, cmdlines

    with subtest("mohub sees the session"):
        sessions = json.loads(machine.succeed(f"mohub --base-url {hub} sessions list --pid {project}"))
        assert session_id in [s["session_id"] for s in sessions["items"]], sessions
  '';
}
