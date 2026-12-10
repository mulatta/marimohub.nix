{
  pkgs,
  module,
  runtime,
}:
let
  sandbox = import ./sandbox-image.nix { inherit pkgs; };

  runtimes = {
    docker = {
      cli = pkgs.docker-client;
      unit = "docker.service";
      group = "docker";
      environment = { };
      host = {
        virtualisation.docker.enable = true;
      };
    };
    podman = {
      cli = pkgs.podman;
      unit = "podman.socket";
      group = "podman";
      environment = {
        CONTAINER_HOST = "unix:///run/podman/podman.sock";
        HOME = "/var/lib/marimohub";
      };
      host = {
        virtualisation.podman.enable = true;
      };
    };
  };

  rt = runtimes.${runtime};
in
pkgs.testers.runNixOSTest {
  name = "marimohub-${runtime}";

  nodes.machine =
    { lib, ... }:
    {
      imports = [
        module
        rt.host
      ];

      virtualisation = {
        memorySize = 4096;
        cores = 4;
        diskSize = 12288;
      };

      environment.etc."marimohub/session-secret".text = "0123456789abcdef0123456789abcdef";

      services.marimohub = {
        enable = true;
        settings = {
          MARIMOHUB_AUTH_BACKEND = "dev";
          MARIMOHUB_APP_BASE_URL = "http://127.0.0.1:3000";
          MARIMOHUB_MCP = "on";
          MARIMOHUB_MCP_MANUAL_TOKENS = "on";
          MARIMOHUB_COMPUTE_BACKEND = runtime;
          MARIMOHUB_COMPUTE_IMAGE = sandbox.ref;
          MARIMOHUB_SANDBOX_EXPOSURE = "proxy";
          MARIMOHUB_SANDBOX_PROXY_ACK_UNTRUSTED = true;
          MARIMOHUB_SANDBOX_AUTH = "on";
        };
        secretFiles.MARIMOHUB_AUTH_SESSION_SECRET = "/etc/marimohub/session-secret";
      };

      systemd.services.marimohub = {
        path = [ rt.cli ];
        inherit (rt) environment;
        wants = [ rt.unit ];
        after = [ rt.unit ];
        wantedBy = lib.mkForce [ ];
        serviceConfig = {
          SupplementaryGroups = [ rt.group ];
        };
      };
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

    machine.wait_for_unit("${rt.unit}")
    machine.succeed("${rt.cli}/bin/${runtime} load -i ${sandbox.image}")

    machine.systemctl("start marimohub.service")
    machine.wait_until_succeeds(f"curl -sf {hub}/api/health", timeout=60)

    project = api("/api/v1/projects", {"name": "${runtime}", "description": ""})["id"]
    notebook = api(
        f"/api/v1/projects/{project}/notebooks",
        {"title": "${runtime}", "description": "", "code": "import marimo\napp = marimo.App()\n"},
    )["id"]
    token = api(
        "/api/v1/me/tokens/mcp",
        {"name": "vm", "expires_in_days": 1, "grant": {"actions": "*", "projects": "*"}},
    )["token"]

    with subtest("a session starts a kernel container"):
        started = time.monotonic()
        for _ in range(3):
            content = mcp(token, "start_session", {"project": project, "notebook": notebook, "wait_seconds": 120})["structuredContent"]
            print(f"start_session after {time.monotonic() - started:.1f}s: {json.dumps(content)}")
            if content["execution"]["ready"]:
                break
        assert content["execution"]["ready"], content
        session_id = content["session_id"]
        container = machine.succeed("${runtime} ps -q --filter ancestor=${sandbox.ref}").split()[0]

    with subtest("the kernel runs code"):
        started = time.monotonic()
        result = mcp(token, "execute_code", {"project": project, "session_id": session_id, "code": "print(1 + 1)"})
        print(f"execute_code returned after {time.monotonic() - started:.1f}s: {json.dumps(result)}")
        assert result["structuredContent"]["stdout"] == "2\n", result

    with subtest("the kernel requires a token and listens on loopback only"):
        cmdlines = machine.succeed(f"${runtime} exec {container} sh -c 'cat /proc/[0-9]*/cmdline'")
        assert "--token-password-file" in cmdlines, cmdlines
        ports = machine.succeed(f"${runtime} port {container}")
        assert all(line.split(" -> ")[1].startswith("127.0.0.1:") for line in ports.splitlines()), ports
  '';
}
