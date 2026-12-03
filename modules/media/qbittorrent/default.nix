{self, ...}: let
  webuiPort = 8081;
  filesPort = 8082;
  torrentingPort = 32881;
  stateDir = "/var/lib/qbittorrent";
  downloadDir = self.lib.mediaDownloadDir;
in {
  flake.lib = {
    qbittorrentWebuiPort = webuiPort;
  };

  # Peers reach qBittorrent on the host's own connection.
  nixos.modules.media = {config, ...}: {
    persistence.directories = [stateDir];
    monitoredUnits = ["qbittorrent.service" "darkhttpd.service"];

    # Seeding would eat the uplink a remote Moonlight session needs.
    gaming.pauseUnits = ["qbittorrent.service"];

    # The ISP's CGNAT leaves IPv4 inbound impossible, so peers arrive over IPv6.
    networking.firewall = {
      allowedTCPPorts = [torrentingPort];
      allowedUDPPorts = [torrentingPort];
    };

    services = {
      qbittorrent = {
        enable = true;
        inherit webuiPort torrentingPort;
        group = self.lib.mediaGroup;
        profileDir = stateDir;
        # The unit reinstalls this file on every start, so the flake owns
        # every preference: a change made in the web UI is lost on the next
        # restart, and gamemode restarts the service for each game.
        serverConfig = {
          LegalNotice.Accepted = true;
          BitTorrent.Session = {
            DefaultSavePath = downloadDir;
            # Stop, never remove: a stopped torrent's files stay until they
            # are filed into the library.
            GlobalMaxRatio = 2;
            GlobalMaxSeedingMinutes = 14 * 24 * 60;
            ShareLimitAction = "Stop";
          };
          # CGNAT leaves nothing to forward, so qBittorrent must not ask for a
          # port.
          # Loopback skips the Web UI password: the NetBird proxy is the only
          # remote path and it connects from loopback, so the proxy's
          # artemis_services ACL is the boundary. No subnet is whitelisted.
          WebUI = {
            LocalHostAuth = false;
            AuthSubnetWhitelistEnabled = false;
          };
        };
      };

      darkhttpd = {
        enable = true;
        # The module always adds --ipv6, which makes darkhttpd parse --addr as
        # an IPv6 literal; it clears IPV6_V6ONLY, so :: also takes IPv4.
        address = "::";
        port = filesPort;
        rootDir = downloadDir;
      };
    };

    # World-readable, because darkhttpd runs under a DynamicUser that is in no
    # group of ours.
    systemd = {
      tmpfiles.settings.qbittorrent-downloads.${downloadDir}.d = {
        inherit (config.services.qbittorrent) user;
        group = self.lib.mediaGroup;
        mode = "0755";
      };

      services.qbittorrent.serviceConfig.UMask = "0002";
    };
  };
}
