# atlas - Hetzner Cloud VPS
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # zola refuses to start without a CA bundle, even though the build is offline.
  website = inputs.website.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs {
    SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
  };

  # Vikunja UI/API stay on the tailnet. Flip this to expose MCP:
  #   true  -> public HTTPS at vikunja.gabrielopesantos.com (Vikunja bearer token)
  #   false -> tailnet-only at vikunja.atlas.gabrielopesantos.com
  vikunjaMcpPublic = true;
  vikunjaUiHost = "vikunja.atlas.gabrielopesantos.com";
  vikunjaMcpHost = if vikunjaMcpPublic then "vikunja.gabrielopesantos.com" else vikunjaUiHost;
  # Vikunja 2.7+ serves Streamable HTTP MCP here; nginx disables buffering.
  vikunjaMcpLocation = {
    proxyPass = "http://127.0.0.1:3456";
    extraConfig = ''
      proxy_buffering off;
      proxy_read_timeout 1h;
    '';
  };
in
{
  imports = [
    ./hardware-configuration.nix

    inputs.disko.nixosModules.disko
    ./disko.nix

    ../../profiles/common.nix
    ../../profiles/secrets.nix
    ../../profiles/server.nix
    ../../profiles/swap.nix

    inputs.self.nixosModules.reverse-proxy
    inputs.self.nixosModules.backup
  ];

  networking.hostName = "atlas";

  # SSH is tailnet-only: tailscale0 is a trusted interface (profiles/
  # tailscale.nix), so sshd stays reachable from the tailnet while port 22
  # is closed to the internet. Break-glass access: Hetzner web console.
  services.openssh.openFirewall = false;

  # Follow the repo unattended: pull main daily and rebuild. New nixpkgs only
  # arrives when flake.lock moves on main (weekly update-flake-lock PR, merged
  # by hand), so the human gate is the PR merge, not the deploy. Rollback
  # semantics apply: a failed build keeps the running system.
  system.autoUpgrade = {
    enable = true;
    flake = "github:gabrielopesantos/nixos-configuration";
    dates = "04:00";
    randomizedDelaySec = "20min";
    allowReboot = true; # kernel/systemd bumps need it to actually apply
    rebootWindow = {
      lower = "04:00";
      upper = "06:00";
    };
  };

  # Hetzner Cloud VMs are legacy BIOS only. The EF02 partition in disko.nix
  # automatically sets boot.loader.grub.devices; do not set boot.loader.grub.device
  # here or it will be duplicated.
  boot.loader.grub = {
    efiSupport = false;
    useOSProber = false;
  };

  services.homepage-dashboard = {
    enable = true;
    listenPort = 8082;
    allowedHosts = "home.atlas.gabrielopesantos.com,localhost:8082,127.0.0.1:8082";
    settings = {
      title = "atlas";
      theme = "dark";
      color = "slate";
    };
    widgets = [
      {
        resources = {
          cpu = true;
          memory = true;
          disk = "/";
        };
      }
      {
        search = {
          provider = "duckduckgo";
          target = "_blank";
        };
      }
    ];
    services = [
      {
        Apps = [
          {
            "Trek" = {
              href = "https://trek.gabrielopesantos.com";
              description = "Trip planner";
              icon = "mdi-airplane";
              siteMonitor = "http://127.0.0.1:3000";
            };
            "Vikunja" = {
              href = "https://${vikunjaUiHost}";
              description = "Tasks";
              icon = "mdi-checkbox-marked-outline";
              siteMonitor = "http://127.0.0.1:3456";
            };
          }
        ];
      }
      {
        Monitoring = [
          {
            "gabrielopesantos" = {
              href = "https://gabrielopesantos.com";
              description = "My Personal Website";
            };
          }
        ];
      }
    ];
  };

  services.reverseProxy = {
    enable = true;
    domain = "gabrielopesantos.com";
    acmeEmail = "me@gabrielopesantos.com";
    private = {
      domain = "atlas.gabrielopesantos.com";
      address = "100.83.163.93"; # atlas's tailnet IP
      acmeEnvironmentFile = config.sops.secrets.cloudflare-acme-env.path;
    };
    apps.homepage = {
      subdomain = "home";
      port = 8082;
    };
    apps.trek = {
      subdomain = "trek";
      port = 3000;
      websockets = true;
      public = true;
    };
    # Tailnet-only UI/API: https://vikunja.atlas.gabrielopesantos.com
    apps.vikunja = {
      subdomain = "vikunja";
      port = 3456;
      websockets = true;
    };
  };

  # TREK's README calls for a higher upload limit (backup/import uploads);
  # the reverseProxy module only sets nginx's recommended defaults, so
  # extend its generated vhost here.
  services.nginx.virtualHosts."trek.gabrielopesantos.com".locations = {
    "/".extraConfig = "client_max_body_size 500m;";
    # MCP responses are Server-Sent Events: buffering must be off, and the
    # stream outlives nginx's default 60s read timeout.
    "/mcp" = {
      proxyPass = "http://127.0.0.1:3000";
      extraConfig = ''
        proxy_buffering off;
        proxy_read_timeout 1h;
      '';
    };
  };

  # Vikunja attachments default to 20MB; leave a little headroom over nginx's 1m.
  # MCP is Streamable HTTP on this same tailnet vhost.
  services.nginx.virtualHosts.${vikunjaUiHost}.locations = {
    "/".extraConfig = "client_max_body_size 25m;";
    "= /api/v2/mcp" = vikunjaMcpLocation;
  };

  # Public MCP only: UI and the rest of the API stay off this vhost.
  # Auth is Vikunja's own API token (Authorization: Bearer), same idea as
  # Trek's /mcp being authenticated by Trek rather than nginx.
  # Literal public hostname so this never collides with the tailnet vhost
  # when vikunjaMcpPublic is false.
  services.nginx.virtualHosts."vikunja.gabrielopesantos.com" = lib.mkIf vikunjaMcpPublic {
    forceSSL = true;
    enableACME = true;
    locations."= /api/v2/mcp" = vikunjaMcpLocation;
    locations."/" = {
      extraConfig = "return 404;";
    };
  };

  virtualisation.podman.enable = true;
  virtualisation.oci-containers.backend = "podman";

  # podman does not auto-create missing bind-mount host dirs (unlike
  # docker); without this the container fails with
  # "Error: statfs /var/lib/trek/data: no such file or directory".
  systemd.tmpfiles.rules = [
    "d /var/lib/trek 0750 root root -"
    "d /var/lib/trek/data 0750 root root -"
    "d /var/lib/trek/uploads 0750 root root -"
    # Root-only: holds VIKUNJA_SERVICE_SECRET, read by systemd as an
    # EnvironmentFile before the DynamicUser service starts.
    "d /var/lib/vikunja-secrets 0700 root root -"
  ];

  virtualisation.oci-containers.containers.trek = {
    # mauriceboe/trek:5.3.0
    image = "mauriceboe/trek@sha256:f65ad939cf6edc8528b5648bd065e554b252fc23a0664494fb891ecddceccf7d";
    # loopback-only publish: podman can insert iptables rules that bypass
    # the NixOS firewall, see modules/nixos/reverse-proxy.nix header.
    ports = [ "127.0.0.1:3000:3000" ];
    volumes = [
      "/var/lib/trek/data:/app/data"
      "/var/lib/trek/uploads:/app/uploads"
    ];
    # OAuth issuer for MCP; must be the public https origin.
    environment.APP_URL = "https://trek.gabrielopesantos.com";
    environmentFiles = [ config.sops.secrets.trek-env.path ];
  };

  # ENCRYPTION_KEY=<openssl rand -hex 32>
  # MUST exist in secrets/secrets.yaml before this config is deployed.
  sops.secrets.trek-env = { };

  # healthchecks.io ping URL (no trailing /fail) for the backup heartbeat.
  # MUST exist in secrets/secrets.yaml before this config is deployed.
  sops.secrets.healthchecks-url = { };

  # Native module (nixpkgs ships Vikunja 2.9.1, which includes the built-in
  # MCP server). SQLite is the module default. Bind loopback only.
  services.vikunja = {
    enable = true;
    frontendScheme = "https";
    frontendHostname = vikunjaUiHost;
    address = "127.0.0.1";
    port = 3456;
    environmentFiles = [ "/var/lib/vikunja-secrets/service-secret.env" ];
    settings = {
      service = {
        timezone = "Europe/Lisbon";
        # Leave registration on until the first account exists, then set
        # this to false and rebuild. The UI is tailnet-only either way.
        enableregistration = true;
      };
      cors.origins = [
        "https://${vikunjaUiHost}"
      ]
      ++ lib.optional vikunjaMcpPublic "https://${vikunjaMcpHost}";
    };
  };

  # JWT/service secret: generated once on the host, never committed.
  # Losing it invalidates sessions and API tokens. Backed up with the db.
  systemd.services.vikunja-service-secret = {
    description = "Generate Vikunja service secret if missing";
    before = [ "vikunja.service" ];
    requiredBy = [ "vikunja.service" ];
    after = [ "systemd-tmpfiles-setup.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "vikunja-service-secret" ''
        secret_file=/var/lib/vikunja-secrets/service-secret.env
        if [ ! -s "$secret_file" ]; then
          umask 077
          printf 'VIKUNJA_SERVICE_SECRET=%s\n' \
            "$(${lib.getExe pkgs.openssl} rand -hex 32)" > "$secret_file"
        fi
      '';
    };
  };

  services.backup = {
    enable = true;
    paths = [
      "/var/lib/trek"
      "/var/lib/vikunja"
      "/var/lib/vikunja-secrets"
    ];
    healthchecksUrlFile = config.sops.secrets.healthchecks-url.path;
  };

  # Serve the static website on the apex domain.
  services.nginx.virtualHosts."gabrielopesantos.com" = {
    default = true;
    forceSSL = true;
    enableACME = true;
    serverAliases = [ "www.gabrielopesantos.com" ];
    root = "${website}/share/website";
    locations."/" = {
      index = "index.html";
    };
  };

  # Cloudflare API token for the DNS-01 wildcard cert, as a lego env file:
  #   CLOUDFLARE_DNS_API_TOKEN=<token with Zone:DNS:Edit on gabrielopesantos.com>
  # MUST exist in secrets/secrets.yaml before this config is deployed.
  sops.secrets.cloudflare-acme-env = { };

  # The homepage module has no bind-address option; its Next.js server reads
  # HOSTNAME. Loopback-only so nothing can reach it except nginx on this host.
  systemd.services.homepage-dashboard.environment.HOSTNAME = "127.0.0.1";

  system.stateVersion = "25.11";
}
