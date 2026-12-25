{self, ...}: let
  httpPort = 8000;
  # 553, not 53: NetBird's embedded DNS resolver binds 53 on this host.
  dnsPort = 553;
in {
  monitoring = {
    scrape.blocky = {
      type = "dns";
      targets = self.lib.monitoringTargets "blocky" "http" "";
    };
    probes.blocky = {
      module = "dns";
      tier = "warning";
      targets = self.lib.monitoringTargets "blocky" "dns" "";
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
        prometheus.enable = true;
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
            ips = ["1.1.1.1" "1.0.0.1"];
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
