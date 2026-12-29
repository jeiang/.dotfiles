{
  self,
  inputs,
  lib,
  ...
}: let
  metricsPort = 2020;
  httpsPort = 443;
  apex = "jeiang.dev";
  websiteHostnames = [apex "aidanpinard.co" "pinard.co.tt"];
  toolSites =
    lib.mapAttrs (name: title: {
      hostname = "${name}.${apex}";
      inherit title;
    }) {
      bill-split = "Bill Splitter";
      mdtable = "Markdown Table Editor";
      rivals = "Rivals Randomizer";
    };
in {
  flake.lib = {inherit websiteHostnames;};

  legion.services.caddy = {
    node = "alda";
    module = "edge";
    units = ["caddy"];
    ports.metrics = metricsPort;
    ports.https = httpsPort;
    publicPorts = [
      {
        port = 80;
        proto = "tcp";
      }
      {
        port = httpsPort;
        proto = "tcp";
      }
    ];
  };

  netbird.meshFlows.caddy = [{port = httpsPort;}];

  lookout = {
    checks = let
      # Status alone passes an empty 200.
      home = host: {
        url = "https://${host}";
        body = "Aidan Pinard - Home";
      };
    in
      {
        Website = home apex;
        "aidanpinard.co" = home "aidanpinard.co";
        "pinard.co.tt" = home "pinard.co.tt";

        # pinard.co.tt is absent: its registry publishes no expiry date.
        "${apex} registration".url = "rdap://pubapi.registry.google/rdap/domain/${apex}";
        "aidanpinard.co registration".url = "whois://whois.registry.co/aidanpinard.co";
      }
      // lib.mapAttrs' (_: site: lib.nameValuePair site.title {url = "https://${site.hostname}";}) toolSites;

    metrics.caddy = let
      match.handler = "subroute";
      answers = code: {
        metric = "caddy_http_request_duration_seconds_count";
        as = "rate";
        times = 60;
        match = match // {inherit code;};
      };
      time = as: {
        metric = "caddy_http_request_duration_seconds";
        times = 1000;
        inherit as match;
      };
    in {
      targets = self.lib.monitoringTargets "caddy" "metrics" "/metrics";
      graphs = {
        requests = {
          title = "Web requests";
          unit = "/min";
          stack = true;
          room = 1;
          series = {
            "2xx" = answers "[12]..";
            "3xx" = answers "3..";
            "4xx" = answers "4..";
            "5xx" = answers "5..";
          };
        };
        latency = {
          title = "Web: time to answer";
          unit = "ms";
          series = lib.genAttrs ["p50" "p95" "p99"] time;
        };
        traffic = {
          title = "Web: sent to visitors";
          unit = "B/s";
          series.sent = {
            metric = "caddy_http_response_size_bytes_sum";
            as = "rate";
            inherit match;
          };
        };
        open = {
          title = "Web: requests in flight";
          series.requests.metric = "caddy_http_requests_in_flight";
        };
      };
    };
  };

  nixos.modules.edge = {
    config,
    lib,
    pkgs,
    ...
  }: let
    host = config.networking.hostName;
    system = pkgs.stdenv.hostPlatform.system;

    website = inputs.website.packages.${system}.default;

    serveRoot = root: ''
      root * ${root}
      file_server
    '';

    # Keeps credential-bearing headers off disk and out of the journal;
    # Location routinely embeds OAuth authorization codes.
    logEncoder = ''
      format filter {
        wrap json
        fields {
          request>headers>Authorization delete
          request>headers>Proxy-Authorization delete
          request>headers>Cookie delete
          resp_headers>Set-Cookie delete
          resp_headers>Location delete
        }
      }
    '';

    renderSite = site: ''
      ${lib.concatStringsSep ", " site.hosts} {
        # Access logging is opt-in per site block.
        log
        ${lib.optionalString site.content ''
        encode zstd gzip
        header {
          Strict-Transport-Security "max-age=31536000"
          X-Content-Type-Options nosniff
          Referrer-Policy strict-origin-when-cross-origin
        }
      ''}
        crowdsec
        ${lib.optionalString site.appsec "appsec"}
        ${lib.optionalString site.dnsChallenge ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
      ''}
        ${site.config}
      }
    '';
  in {
    options.edge.sites = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule ({name, ...}: {
        options = {
          hosts = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [name];
          };
          content = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Browser-facing: compressed, with transport and sniffing headers.";
          };
          appsec = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Run CrowdSec AppSec on the whole site; off for sites that place it per handle or skip it.";
          };
          dnsChallenge = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Issue the certificate over DNS-01 through Cloudflare instead of HTTP-01.";
          };
          config = lib.mkOption {type = lib.types.lines;};
        };
      }));
      default = {};
      description = "Public site blocks of the edge Caddy, all behind the CrowdSec bouncer.";
    };

    config = {
      edge.sites =
        {
          # Caddy 2.10+ reuses this DNS-01 wildcard for the other jeiang.dev
          # sites, so none of them needs its own tls directive.
          ${apex} = {
            hosts = [apex "*.${apex}"];
            content = true;
            dnsChallenge = true;
            config = ''
              @apex host ${apex}
              handle @apex {
                ${serveRoot website}
              }

              handle {
                respond 404
              }
            '';
          };
        }
        // lib.genAttrs (lib.remove apex websiteHostnames) (_: {
          content = true;
          dnsChallenge = true;
          config = serveRoot website;
        })
        // {
          ${toolSites.bill-split.hostname} = {
            content = true;
            config = serveRoot "${inputs.bill-splitter.packages.${system}.default}/dist";
          };

          ${toolSites.mdtable.hostname} = {
            content = true;
            config = serveRoot inputs.markdown-table-live-editor.packages.${system}.default;
          };

          ${toolSites.rivals.hostname} = {
            content = true;
            config = serveRoot inputs.character-randomizer.packages.${system}.default;
          };

          "github.jeiang.dev".config = "redir https://github.com/jeiang{uri} 301";
        };

      # The caddy module only formats the file, and that accepts a directive that does not exist.
      system.checks = [
        # Caddy fills the key in while it parses.
        (pkgs.runCommand "caddy-adapt" {CROWDSEC_LAPI_KEY = "unused";} ''
          ${lib.getExe config.services.caddy.package} adapt --adapter caddyfile --config ${config.services.caddy.configFile} >$out
        '')
      ];

      services.caddy = {
        enable = true;
        package = self.packages.${system}.caddy;
        # CAA on the three zones only permits letsencrypt.org; pin here so
        # Caddy's ZeroSSL fallback never hits the CA and fails automatic HTTPS.
        acmeCA = "https://acme-v02.api.letsencrypt.org/directory";

        logFormat = ''
          level INFO
          ${logEncoder}
        '';

        globalConfig = ''
          # Runtime + per-site access records to stderr -> journal -> lookout.
          log journald {
            output stderr
            ${logEncoder}
            level INFO
          }

          # The admin API stays loopback-only (unauthenticated config
          # mutation); metrics are served from the metrics site instead.
          metrics

          # Without this every client_ip is a Cloudflare PoP, and a CrowdSec
          # decision bans every visitor behind that PoP.
          servers {
            trusted_proxies cloudflare {
              interval 12h
              timeout 15s
            }
            client_ip_headers Cf-Connecting-Ip
            # No UDP 443 is open, so advertising HTTP/3 only sends clients on a failed QUIC attempt.
            protocols h1 h2
          }
        '';

        extraConfig = ''
          # 2019 would collide with the admin API listener; plain http://
          # skips automatic HTTPS/ACME for this private-network-only block.
          http://${self.lib.legionNodes.${host}.privateIPv4}:${toString metricsPort} {
            metrics /metrics
          }

          # Takes the automatic HTTPS redirects: `servers` does not cover the port 80 server Caddy would make for them.
          http:// {
            log
          }

          ${lib.concatMapStringsSep "\n" renderSite (builtins.attrValues config.edge.sites)}
        '';

        environmentFile = config.sops.templates."caddy.env".path;
      };

      sops = {
        secrets.${self.lib.cloudflareDnsToken.secret}.sopsFile = self.lib.cloudflareDnsToken.sopsFile;

        templates."caddy.env" = {
          owner = config.services.caddy.user;
          group = config.services.caddy.group;
          restartUnits = ["caddy.service"];
          content = ''
            CLOUDFLARE_API_TOKEN=${config.sops.placeholder.${self.lib.cloudflareDnsToken.secret}}
          '';
        };
      };

      systemd.services.caddy.serviceConfig.MemoryMax = "256M";
    };
  };
}
