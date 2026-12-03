{
  self,
  inputs,
  config,
  ...
}: let
  # WorkingDirectory=dataDir, so the app's relative default paths resolve
  # to ${dataDir}/data/*.
  dataDir = "/mnt/pocket-id";
  appPort = 1411;
  hostname = "auth.jeiang.dev";
in {
  # Groups and OIDC clients are declared under pocketId, each next to the
  # service that uses it; `just pocket-id-plan` compares them with the server.
  imports = [inputs.pocket-id-nix.lib.module];

  flake.lib.pocketIdUrl = "https://${hostname}";

  pocketId = {
    server = self.lib.pocketIdUrl;
    prune = {
      groups = true;
      clients = true;
    };

    # Atrium and Tinyauth run outside this flake.
    groups = {
      atrium_access.friendlyName = "atrium access";
      atrium_admin.friendlyName = "atrium admin";
    };
    clients = {
      atrium = {
        id = "91089791-ffe4-4826-b616-2ce9f9c0eaa7";
        name = "Atrium";
        callbackURLs = ["https://atrium.jeiang.dev/auth/callback"];
        isPublic = false;
        pkceEnabled = true;
        skipConsent = true;
        isGroupRestricted = true;
        allowedUserGroups = ["atrium_access" "atrium_admin"];
      };
      tinyauth = {
        id = "97358913-aaea-4890-ad21-21839403f05d";
        name = "Tinyauth";
        description = "Tinyauth is the tiniest OpenID Connect™ Certified authentication and authorization server for your self-hosted applications.";
        callbackURLs = ["https://tinyauth.jeiang.dev/api/oauth/callback/pocketid"];
        isPublic = false;
        pkceEnabled = true;
        skipConsent = true;
        isGroupRestricted = true;
        allowedUserGroups = ["atrium_access" "atrium_admin"];
      };
    };
  };

  perSystem = {pkgs, ...}: let
    desired = pkgs.writeText "pocket-id-desired.json" (builtins.toJSON config.pocketId.desired);
  in {
    # Input to `just pocket-id-plan`.
    packages.pocket-id-desired = desired;
    checks.pocket-id-desired = desired;
  };

  # /healthz returns 204 No Content; 200 elsewhere is just the SPA
  # fallback, which says nothing about backend health.
  gatus.endpoints."Pocket ID" = {
    group = "Services";
    url = "${self.lib.pocketIdUrl}/healthz";
    conditions = ["[STATUS] == 204"];
  };

  monitoring.probes.pocket-id = {
    module = "http_2xx";
    tier = "critical";
    targets = self.lib.monitoringTargets "pocket-id" "app" "/healthz";
  };

  # Ungated: its clients are machines, for which a proof-of-work interstitial is an outage.
  nixos.modules.edge = {config, ...}: {
    edge.sites.${hostname}.config = "reverse_proxy ${self.lib.serviceAddress config.networking.hostName "pocket-id"}:${toString appPort}";
  };

  legion.services.pocket-id = {
    node = "vida";
    module = "pocket-id";
    stateful = true;
    units = ["pocket-id"];
    ports.app = appPort;
    volume = {
      name = "legion-pocket-id";
      mountpoint = dataDir;
      sizeGiB = 10;
    };
    backupSet = [dataDir];
  };

  nixos.modules.pocket-id = {
    config,
    lib,
    pkgs,
    ...
  }: let
    sopsFile = ./secrets.yaml;
  in {
    services.pocket-id = {
      enable = true;
      inherit dataDir;
      settings =
        self.lib.otlpTracesEnv config.networking.hostName "pocket-id"
        // {
          APP_URL = self.lib.pocketIdUrl;
          TRUST_PROXY = true;
          UI_CONFIG_DISABLED = true;
          ALLOW_USER_SIGNUPS = "withToken";
          SIGNUP_DEFAULT_USER_GROUP_IDS = builtins.toJSON [
            "88b3805f-275a-4f55-b3a9-d31d918d2ac3"
            "b652bdf8-f4c7-4c25-9552-7d93912fec40"
          ];
          EMAIL_VERIFICATION_ENABLED = true;
          EMAIL_LOGIN_NOTIFICATION_ENABLED = true;
          EMAIL_ONE_TIME_ACCESS_AS_ADMIN_ENABLED = true;
          EMAIL_API_KEY_EXPIRATION_ENABLED = true;
          SMTP_HOST = "smtp.mail.me.com";
          SMTP_PORT = 587;
          SMTP_TLS = "starttls";
          SMTP_FROM = "noreply@jeiang.dev";
          SMTP_USER = "jeiang";
        };
      credentials.SMTP_PASSWORD = config.sops.secrets."pocket-id/smtp-password".path;
      environmentFile = config.sops.templates."pocket-id.env".path;
    };

    systemd.services.pocket-id =
      lib.recursiveUpdate
      {
        serviceConfig.MemoryMax = "256M";
      }
      (self.lib.mountGuard dataDir {
        inherit pkgs;
        owner = "pocket-id";
        mode = "0755";
      });

    sops = {
      secrets = {
        "pocket-id/encryption-key" = {inherit sopsFile;};
        "pocket-id/static-api-key" = {inherit sopsFile;};
        "pocket-id/smtp-password" = {
          inherit sopsFile;
          restartUnits = ["pocket-id.service"];
        };
      };
      templates."pocket-id.env" = {
        owner = config.services.pocket-id.user;
        restartUnits = ["pocket-id.service"];
        content = ''
          ENCRYPTION_KEY=${config.sops.placeholder."pocket-id/encryption-key"}
          STATIC_API_KEY=${config.sops.placeholder."pocket-id/static-api-key"}
        '';
      };
    };
  };
}
