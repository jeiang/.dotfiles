{self, ...}: let
  webuiPort = 8081;
  filesPort = 8082;
  torrentingPort = 32881;
  stateDir = "/var/lib/qbittorrent";
  apiKeyFile = "${stateDir}/api-key";
  apiKeyUnit = "qbittorrent-api-key";
  downloadDir = self.lib.mediaDownloadDir;
in {
  flake.lib = {
    qbittorrentWebuiPort = webuiPort;
    qbittorrentApiKeyFile = apiKeyFile;
    qbittorrentApiKeyUnit = "${apiKeyUnit}.service";
  };

  # Peers reach qBittorrent on the host's own connection.
  nixos.modules.media = {
    config,
    lib,
    pkgs,
    ...
  }: let
    configDir = "${stateDir}/qBittorrent/config";
    # The key goes into the config the unit just reinstalled, read from its
    # file so it never reaches the Nix store or an argument list.
    apiKeyConfig = pkgs.writeShellScript "qbittorrent-api-key-config" ''
      set -eu
      umask 077
      chmod 0700 ${configDir}
      ${lib.getExe pkgs.gawk} -v keyfile=${apiKeyFile} '
        BEGIN { if ((getline key < keyfile) <= 0) exit 1 }
        { print }
        $0 == "[WebUI]" { print "APIKey=" key; added = 1 }
        END { exit !added }
      ' ${configDir}/qBittorrent.conf > ${configDir}/qBittorrent.conf.new
      mv ${configDir}/qBittorrent.conf.new ${configDir}/qBittorrent.conf
    '';
  in {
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

      services = {
        ${apiKeyUnit} = {
          description = "qBittorrent Web API key";
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            UMask = "0077";
          };
          script = ''
            [ -s ${apiKeyFile} ] && exit 0
            key=$(head -c 21 /dev/urandom | base64 | tr '+/' '-_')
            printf 'qbt_%s' "$key" > ${apiKeyFile}.new
            chown ${config.services.qbittorrent.user} ${apiKeyFile}.new
            chmod 0400 ${apiKeyFile}.new
            mv ${apiKeyFile}.new ${apiKeyFile}
          '';
        };

        qbittorrent = {
          requires = ["${apiKeyUnit}.service"];
          after = ["${apiKeyUnit}.service"];
          serviceConfig = {
            ExecStartPre = lib.mkAfter ["${apiKeyConfig}"];
            UMask = "0002";
          };
        };
      };
    };
  };
}
