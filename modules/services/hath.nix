{
  self,
  lib,
  ...
}: let
  dataDir = "/mnt/hath";
  port = 8888;
in {
  # H@H serves /metrics on the same TLS-wrapped listener as the client itself.
  lookout.metrics.hath = {
    targets = map (t: "https://${t}") (self.lib.monitoringTargets "hath" "app" "/metrics");
    graphs = {
      served = {
        title = "H@H: traffic";
        unit = "B/s";
        series = lib.genAttrs ["sent" "received"] (way: {
          metric = "hath_cache_${way}_size_bytes_total";
          as = "rate";
        });
      };
      files = {
        title = "H@H: files sent";
        unit = "/min";
        series.files = {
          metric = "hath_cache_sent_total";
          as = "rate";
          times = 60;
        };
      };
      cache = {
        title = "H@H: cache";
        unit = "B";
        series = {
          used.metric = "hath_cache_size_bytes";
          capacity.metric = "hath_cache_capacity_bytes";
        };
      };
    };
  };

  legion.services.hath = {
    node = "peria";
    module = "hath";
    stateful = true;
    units = ["hath"];
    ports.app = port;
    publicPorts = [
      {
        inherit port;
        proto = "tcp";
      }
    ];
    volume = {
      name = "legion-hath";
      mountpoint = dataDir;
      sizeGiB = 30;
    };
    backupSet = ["${dataDir}/data" "${dataDir}/cache"];
  };

  # No edge route: Caddy cannot proxy H@H's binary protocol.
  nixos.modules.hath = {
    lib,
    pkgs,
    ...
  }: {
    users.groups.hath = {};
    users.users.hath = {
      isSystemUser = true;
      group = "hath";
    };

    systemd.services.hath =
      lib.recursiveUpdate
      {
        description = "Hentai@Home client (hath-rust)";
        after = ["network-online.target"];
        wants = ["network-online.target"];
        wantedBy = ["multi-user.target"];
        serviceConfig = {
          ExecStart = lib.escapeShellArgs [
            (lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.hath-rust)
            "--port"
            (toString port)
            "--cache-dir"
            "${dataDir}/cache"
            "--data-dir"
            "${dataDir}/data"
            "--download-dir"
            "${dataDir}/download"
            "--log-dir"
            "${dataDir}/log"
            "--temp-dir"
            "/tmp"
            "--enable-metrics"
          ];
          Restart = "on-failure";
          RestartSec = 5;
          User = "hath";
          Group = "hath";
          PrivateTmp = true;
          # A public-facing third-party binary: it may write only its Volume.
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ReadWritePaths = [dataDir];
          ProtectHome = true;
          PrivateDevices = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
          RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
          MemoryMax = "256M";
        };
      }
      (self.lib.mountGuard dataDir {
        inherit pkgs;
        owner = "hath";
        mode = "0750";
      });
  };
}
