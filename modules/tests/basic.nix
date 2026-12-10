{ pkgs, module }:
pkgs.testers.runNixOSTest {
  name = "marimohub-basic";

  nodes.machine = {
    imports = [ module ];

    environment.etc = {
      "marimohub/session-secret".text = "session-secret-from-credential";
      "marimohub/env".text = "MARIMOHUB_DEV_NAME=Name From Env File";
      "marimohub/kubeconfig".text = "apiVersion: v1";
    };

    services.marimohub = {
      enable = true;
      settings = {
        MARIMOHUB_AUTH_BACKEND = "dev";
        MARIMOHUB_COMPUTE_BACKEND = "none";
      };
      secretFiles.MARIMOHUB_AUTH_SESSION_SECRET = "/etc/marimohub/session-secret";
      environmentFiles = [ "/etc/marimohub/env" ];
      kubeconfigFile = "/etc/marimohub/kubeconfig";
    };
  };

  testScript = ''
    import json

    def service_env():
        pid = machine.succeed("systemctl show -p MainPID --value marimohub").strip()
        raw = machine.succeed(f"tr '\\0' '\\n' < /proc/{pid}/environ")
        return dict(line.split("=", 1) for line in raw.splitlines() if "=" in line)

    def api(method, path, body=None):
        data = f"-d '{json.dumps(body)}' -H 'content-type: application/json'" if body else ""
        return json.loads(machine.succeed(f"curl -sf -X {method} {data} http://127.0.0.1:3000{path}"))

    machine.wait_for_unit("marimohub.service")
    machine.wait_until_succeeds("curl -sf http://127.0.0.1:3000/api/health")

    with subtest("listens on loopback only"):
        machine.succeed("ss -ltnH 'sport = :3000' | grep -q '127.0.0.1:3000'")
        machine.fail("ss -ltnH 'sport = :3000' | grep -v '127.0.0.1:3000' | grep -q .")

    with subtest("secret files, environment files and kubeconfig reach the service"):
        env = service_env()
        assert env["MARIMOHUB_AUTH_SESSION_SECRET"] == "session-secret-from-credential", env
        assert env["MARIMOHUB_DEV_NAME"] == "Name From Env File", env
        assert env["KUBECONFIG"] == "/run/credentials/marimohub.service/kubeconfig", env
        machine.succeed("grep -q 'apiVersion: v1' /run/credentials/marimohub.service/kubeconfig")

    with subtest("serves the web app"):
        machine.succeed("curl -sf http://127.0.0.1:3000/ | grep -qi '<html'")

    with subtest("a project survives a restart"):
        created = api("POST", "/api/v1/projects", {"name": "nixos-test", "description": "created by the VM test"})
        assert created["success"], created
        machine.systemctl("restart marimohub.service")
        machine.wait_until_succeeds("curl -sf http://127.0.0.1:3000/api/health")
        names = [p["name"] for p in api("GET", "/api/v1/projects")["data"]["items"]]
        assert "nixos-test" in names, names

    with subtest("state stays in the state directory"):
        machine.succeed("test -d /var/lib/private/marimohub/storage")
  '';
}
