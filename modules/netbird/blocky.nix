{
  self,
  lib,
  ...
}: let
  httpPort = 8000;
  # 553, not 53: NetBird's embedded DNS resolver binds 53 on this host.
  dnsPort = 553;
in {
  monitoring.probes.blocky = {
    module = "dns";
    targets = self.lib.monitoringTargets "blocky" "dns" "";
  };

  lookout.metrics.blocky = {
    targets = self.lib.monitoringTargets "blocky" "http" "/metrics";
    graphs = {
      queries = {
        title = "DNS answers";
        unit = "/min";
        stack = true;
        room = 2;
        by = {
          metric = "blocky_response_total";
          as = "rate";
          times = 60;
          label = "response_type";
          max = 6;
        };
      };
      latency = {
        title = "DNS answer time";
        unit = "ms";
        series = lib.genAttrs ["p50" "p95"] (as: {
          metric = "blocky_request_duration_seconds";
          times = 1000;
          inherit as;
        });
      };
      clients = {
        title = "DNS queries by client";
        unit = "/min";
        stack = true;
        by = {
          metric = "blocky_query_total";
          as = "rate";
          times = 60;
          label = "client";
        };
      };
      lists = {
        title = "Names on the blocklists";
        series.names.metric = "blocky_denylist_cache_entries";
      };
    };
  };

  legion.services.blocky = {
    node = "vida";
    module = "blocky";
    units = ["blocky"];
    ports = {
      http = httpPort;
      dns = dnsPort;
    };
  };

  nixos.modules.blocky = {
    services.blocky = {
      enable = true;
      settings = {
        blocking = {
          blockType = "nxDomain";
          clientGroupsBlock.default = ["ads"];
          loading = {
            # Answer from the cache and upstreams while the lists download.
            strategy = "fast";
            # The large hagezi list needs longer than the 5s default download timeout.
            downloads.timeout = "2m";
          };
          denylists.ads = [
            "https://raw.githubusercontent.com/StevenBlack/hosts/master/alternates/fakenews/hosts"
            "https://raw.githubusercontent.com/StevenBlack/hosts/master/alternates/gambling-only/hosts"
            # hagezi moved its hosts files to a legacy repository; the wildcard format is the one it lists for Blocky.
            "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/pro.plus.txt"
            "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/tif.txt"
          ];
        };
        caching = {
          prefetching = true;
          minTime = "5m";
        };
        # The graphs and tables name a machine, not its address.
        clientLookup.clients = lib.mapAttrs (_: address: [address]) self.lib.netbirdPeers;
        prometheus.enable = true;
        statistics.enable = true;
        ports = {
          dns = dnsPort;
          http = httpPort;
        };
        # Encrypted upstreams only. The bootstrap IPs resolve their names without the host resolver, which may lead back to Blocky.
        upstreams.groups.default = [
          "tcp-tls:one.one.one.one:853"
          "tcp-tls:dns.google:853"
          "tcp-tls:dns.quad9.net:853"
        ];
        bootstrapDns = [
          {
            upstream = "tcp-tls:one.one.one.one:853";
            ips = self.lib.cloudflareDns;
          }
          {
            upstream = "tcp-tls:dns.quad9.net:853";
            ips = self.lib.quad9;
          }
        ];
        log = {
          level = "info";
          format = "text";
        };
      };
    };

    systemd.services.blocky = {
      after = [self.lib.netbirdUnit];
      wants = [self.lib.netbirdUnit];
      # A refresh parses the new hagezi lists while the old ones are live, so allow memory headroom.
      serviceConfig.MemoryMax = "1G";
    };
  };
}
