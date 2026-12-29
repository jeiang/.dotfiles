{
  self,
  lib,
  ...
}: let
  mainUnit = "netbird-server";
  dataDir = "/mnt/netbird";

  domain = self.lib.netbirdDomain;
  # The edge's @relay route; the server advertises it and the relay announces it, so they must match.
  relayAddress = "rels://${domain}:443";

  httpPort = 80;
  serverMetricsPort = 9090;
  serverHealthPort = 9000;

  stunPort = 3478;
  relayPort = 8080;
  relayMetricsPort = 9091;
  relayHealthPort = 9001;
in {
  flake.lib = {
    netbirdDomain = "netbird.jeiang.dev";
    netbirdDnsDomain = "jeiang.vpn";
  };

  monitoring.probes = {
    # :80 multiplexes gRPC + the management HTTP API, so a TCP connect
    # (not a plain GET) is the reliable liveness signal.
    netbird-server = {
      module = "tcp_connect";
      targets = self.lib.monitoringTargets "netbird-server" "http" "";
    };
    netbird-relay = {
      module = "http_2xx";
      targets = self.lib.monitoringTargets "netbird-relay" "health" "/health";
    };
  };

  # "/" is the edge's static dashboard, up even with netbird-server
  # down; this path is served by netbird-server itself.
  # The client's ID and secret are in the management database's identity provider.
  pocketId = {
    groups.netbird.friendlyName = "Netbird Access";
    clients.netbird = {
      id = "9cedf907-7a2d-48ca-9814-e7c684772e0c";
      name = "Netbird";
      callbackURLs = ["https://${domain}/oauth2/callback"];
      launchURL = "https://${domain}";
      isPublic = false;
      pkceEnabled = false;
      skipConsent = false;
      isGroupRestricted = true;
      allowedUserGroups = ["netbird"];
    };
  };

  lookout = {
    # The edge does not proxy this name through Cloudflare, so the certificate checked here is Caddy's own wildcard.
    checks.NetBird.url = "https://${domain}/oauth2/.well-known/openid-configuration";

    metrics.netbird = let
      calls = name: {
        metric = "management_grpc_${name}_request_counter_total";
        as = "rate";
        times = 60;
      };
    in {
      targets = self.lib.monitoringTargets "netbird-server" "metrics" "/metrics";
      graphs = {
        peers = {
          title = "NetBird: connected devices";
          series.devices.metric = "management_grpc_connected_streams_ratio";
        };
        calls = {
          title = "NetBird: calls";
          unit = "/min";
          stack = true;
          series = lib.genAttrs ["sync" "login"] calls;
        };
        sync = {
          title = "NetBird: time to answer a sync";
          unit = "ms";
          series = lib.genAttrs ["p50" "p95"] (as: {
            metric = "management_grpc_sync_request_duration_ms_milliseconds";
            inherit as;
          });
        };
      };
    };
  };

  legion.services = {
    # The edge serves the dashboard and fronts the API; long-lived
    # gRPC/WebSocket streams stay off the Cloudflare proxy.
    caddy.publicHostnames = [domain];

    netbird-server = {
      node = "vida";
      module = "netbird-server";
      stateful = true;
      units = [mainUnit];
      ports = {
        http = httpPort;
        metrics = serverMetricsPort;
      };
      volume = {
        name = "legion-netbird";
        mountpoint = dataDir;
        sizeGiB = 10;
      };
      backupSet = [dataDir];
    };

    # Started by the netbird-server module above; no module of its own.
    netbird-relay = {
      node = "vida";
      units = ["netbird-relay"];
      ports = {
        relay = relayPort;
        metrics = relayMetricsPort;
        health = relayHealthPort;
      };
      publicHostnames = ["stun.${domain}"];
      publicPorts = [
        {
          port = stunPort;
          proto = "udp";
        }
      ];
    };
  };

  nixos.modules = {
    netbird-server = {
      config,
      lib,
      pkgs,
      ...
    }: let
      system = pkgs.stdenv.hostPlatform.system;
      edge = self.lib.serviceAddress config.networking.hostName "caddy";
      serverPkg = self.packages.${system}.netbird-server;
      relayPkg = self.packages.${system}.netbird-relay;

      sopsFile = ./secrets.yaml;

      configYaml = ''
        server:
          listenAddress: ":${toString httpPort}"
          exposedAddress: "https://${domain}:443"
          metricsPort: ${toString serverMetricsPort}
          healthcheckAddress: ":${toString serverHealthPort}"
          logLevel: "info"
          logFile: "console"
          tls:
            certFile: ""
            keyFile: ""
            letsencrypt:
              enabled: false
              dataDir: ""
              domains: []
              email: ""
              awsRoute53: false
          authSecret: "${config.sops.placeholder."netbird/relay-auth-secret"}"
          dataDir: "${dataDir}"
          stuns:
            - uri: "stun:stun.${domain}:${toString stunPort}"
              proto: "udp"
          relays:
            addresses:
              - "${relayAddress}"
            secret: "${config.sops.placeholder."netbird/relay-auth-secret"}"
            credentialsTTL: "24h"
          disableAnonymousMetrics: true
          disableGeoliteUpdate: false
          # Client addresses come from X-Forwarded-For, which only the edge may set; unset, the server believes anyone.
          reverseProxy:
            trustedHTTPProxies: ["${edge}/32"]
            trustedPeers: ["${edge}/32"]
          auth:
            # Everyone signs in through the PocketID identity provider (set up
            # in the management database; its Pocket ID client admits only the
            # `netbird` group). Turning local login back on needs this set to
            # false and a vida deploy; API tokens (nb-nix) work either way.
            issuer: "https://${domain}/oauth2"
            localAuthDisabled: true
            signKeyRefreshEnabled: true
            sessionCookieEncryptionKey: "${config.sops.placeholder."netbird/idp-session-cookie-encryption-key"}"
            dashboardRedirectURIs:
              - "https://${domain}/nb-auth"
              - "https://${domain}/nb-silent-auth"
            cliRedirectURIs:
              - "http://localhost:53000/"
          store:
            engine: "sqlite"
            dsn: ""
            encryptionKey: "${config.sops.placeholder."netbird/store-encryption-key"}"
      '';
    in {
      sops = {
        secrets = {
          "netbird/store-encryption-key" = {inherit sopsFile;};
          "netbird/relay-auth-secret" = {inherit sopsFile;};
          "netbird/idp-session-cookie-encryption-key" = {inherit sopsFile;};
        };

        templates = {
          "netbird-server-config.yaml" = {
            owner = "netbird";
            group = "netbird";
            restartUnits = ["${mainUnit}.service"];
            content = configYaml;
          };

          "netbird-relay.env" = {
            restartUnits = ["netbird-relay.service"];
            content = "NB_AUTH_SECRET=${config.sops.placeholder."netbird/relay-auth-secret"}\n";
          };
        };
      };

      users.groups.netbird = {};
      users.users.netbird = {
        isSystemUser = true;
        group = "netbird";
      };

      systemd = {
        services = {
          ${mainUnit} =
            lib.recursiveUpdate
            {
              description = "NetBird unified management/signal server";
              after = ["network-online.target"];
              wants = ["network-online.target"];
              wantedBy = ["multi-user.target"];
              serviceConfig =
                self.lib.sandbox
                // {
                  ExecStart = "${lib.getExe serverPkg} --config ${config.sops.templates."netbird-server-config.yaml".path}";
                  Restart = "on-failure";
                  RestartSec = 5;
                  User = "netbird";
                  Group = "netbird";
                  AmbientCapabilities = ["CAP_NET_BIND_SERVICE"];
                  CapabilityBoundingSet = ["CAP_NET_BIND_SERVICE"];
                  ReadWritePaths = [dataDir];
                  MemoryMax = "320M";
                };
            }
            (self.lib.mountGuard dataDir {
              inherit pkgs;
              owner = "netbird";
              mode = "0750";
            });

          netbird-relay = {
            description = "NetBird relay + STUN server";
            after = ["network-online.target"];
            wants = ["network-online.target"];
            wantedBy = ["multi-user.target"];
            serviceConfig =
              self.lib.sandbox
              // {
                # Options, not NB_ variables: the relay ignores a variable it does not know.
                ExecStart = "${lib.getExe relayPkg} ${lib.cli.toCommandLineShellGNU {} {
                  listen-address = ":${toString relayPort}";
                  # Advertised address: peers reach the relay through the edge, not relayPort directly.
                  exposed-address = relayAddress;
                  enable-stun = true;
                  stun-ports = stunPort;
                  log-level = "info";
                  metrics-port = relayMetricsPort;
                  health-listen-address = ":${toString relayHealthPort}";
                }}";
                EnvironmentFile = [config.sops.templates."netbird-relay.env".path];
                Restart = "on-failure";
                RestartSec = 5;
                DynamicUser = true;
                CapabilityBoundingSet = [""];
                MemoryMax = "96M";
              };
          };
        };
      };
    };

    edge = {
      config,
      pkgs,
      ...
    }: let
      system = pkgs.stdenv.hostPlatform.system;
      server = self.lib.serviceAddress config.networking.hostName "netbird-server";
      dashboard = config.services.netbird.server.dashboard.finalDrv;
    in {
      services.netbird.server.dashboard = {
        enable = true;
        package = self.packages.${system}.netbird-dashboard;
        managementServer = "https://${domain}";
        settings = {
          AUTH_AUDIENCE = "netbird-dashboard";
          AUTH_CLIENT_ID = "netbird-dashboard";
          AUTH_AUTHORITY = "https://${domain}/oauth2";
          AUTH_SUPPORTED_SCOPES = "openid profile email groups";
          AUTH_REDIRECT_URI = "/nb-auth";
          AUTH_SILENT_REDIRECT_URI = "/nb-silent-auth";
          USE_AUTH0 = false;
        };
      };

      # appsec only on the dashboard handles: @grpc/@backend/@relay are
      # long-lived gRPC/WebSocket streams kept out of AppSec.
      edge.sites.${domain} = {
        appsec = false;
        config = ''
          @grpc path /signalexchange.SignalExchange/* /management.ManagementService/* /management.ProxyService/*
          handle @grpc {
            # Every signal message is a request of its own, too many to log.
            log_skip
            # Caddy aborts a request body that is idle for 1m, and a gRPC stream's body idles for the
            # stream's whole life. The directive cannot switch the limit off, only raise it.
            timeouts {
              read_timeout 8760h
            }
            reverse_proxy h2c://${server}:${toString httpPort}
          }

          @backend path /api/* /oauth2/* /ws-proxy/*
          handle @backend {
            reverse_proxy ${server}:${toString httpPort} {
              transport http {
                read_timeout 15m
              }
            }
          }

          @relay path /relay*
          handle @relay {
            reverse_proxy ${self.lib.serviceAddress config.networking.hostName "netbird-relay"}:${toString relayPort} {
              transport http {
                read_timeout 15m
              }
            }
          }

          # IronRDP WASM bundle the nixpkgs dashboard doesn't carry. Must
          # precede the fallback handle or the module import gets index.html.
          handle_path /ironrdp-pkg/* {
            appsec
            root * ${self.packages.${system}.netbird-ironrdp-web}
            file_server
          }

          # Next.js `output: "export"` build: the {path}.html candidate is
          # what makes a direct /networks hit resolve; without it deep
          # links hydrate the wrong route tree and hard-reload forever.
          handle {
            appsec
            root * ${dashboard}
            try_files {path} {path}.html {path}/index.html /index.html
            file_server
          }
        '';
      };
    };
  };
}
