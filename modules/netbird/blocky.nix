{self, ...}: let
  httpPort = 8000;
  # 553, not 53: NetBird's embedded DNS resolver binds 53 on these hosts.
  dnsPort = 553;

  service = node: module: {
    inherit node module;
    units = ["blocky"];
    ports = {
      http = httpPort;
      dns = dnsPort;
    };
  };

  listen = host: port:
    if host == null
    then port
    else "${host}:${toString port}";

  # meshOnly binds the node's NetBird address instead of every interface.
  mkBlocky = meshOnly: {
    config,
    lib,
    ...
  }: let
    host =
      if meshOnly
      then self.lib.netbirdPeers.${config.networking.hostName}
      else null;
  in {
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
          dns = listen host dnsPort;
          http = listen host httpPort;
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

    systemd.services.blocky = lib.mkMerge [
      {
        after = [self.lib.netbirdUnit];
        wants = [self.lib.netbirdUnit];
        # A refresh parses the new hagezi lists while the old ones are live, so allow memory headroom.
        serviceConfig.MemoryMax = "1G";
      }
      (lib.mkIf meshOnly {
        # The mesh address appears only once NetBird connects; keep retrying the bind until then.
        startLimitIntervalSec = 0;
        serviceConfig.RestartSec = 5;
      })
    ];
  };
in {
  netbird.meshFlows.blocky = [{port = httpPort;}];

  monitoring = {
    scrape.blocky = {
      type = "dns";
      targets = self.lib.monitoringTargets "blocky" "http" "" ++ self.lib.monitoringTargets "blocky-ricklent" "http" "";
    };
    probes.blocky = {
      module = "dns";
      tier = "warning";
      targets = self.lib.monitoringTargets "blocky" "dns" "" ++ self.lib.monitoringTargets "blocky-ricklent" "dns" "";
    };
  };

  legion.services = {
    blocky = service "vida" "blocky";
    blocky-ricklent = service "ricklent" "blocky-ricklent";
  };

  nixos.modules = {
    blocky = mkBlocky false;
    blocky-ricklent = mkBlocky true;
  };
}
