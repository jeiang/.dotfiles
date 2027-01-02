{
  self,
  inputs,
  ...
}: let
  port = 4321;
  stateDir = "/var/lib/portfolio";
  database = "${stateDir}/portfolio.db";
  siteHostname = "noelejoshua.com";
  blogHostname = "blog.noelejoshua.com";
  learnHostname = "learn.noelejoshua.com";
in {
  flake.lib.portfolioHostnames = [siteHostname blogHostname learnHostname];

  lookout.checks = {
    Portfolio = {
      url = "https://${siteHostname}";
      body = "Joshua Noel";
    };
    "Portfolio blog" = {
      url = "https://${blogHostname}";
      body = "Writing";
    };
    "Portfolio lectures" = {
      url = "https://${learnHostname}";
      body = "Joshua Noel";
    };
  };

  legion.services.portfolio = {
    # Off the edge node: alda has no restic credentials.
    node = "vida";
    module = "portfolio";
    stateful = true;
    units = ["portfolio"];
    ports.app = port;
    backupSet = [stateDir];
  };

  # In its owner's Cloudflare account, proxied, so not in dns/: renews via
  # HTTP-01 rather than DNS-01.
  nixos.modules.edge = {config, ...}: {
    edge.sites.${siteHostname} = {
      hosts = self.lib.portfolioHostnames;
      content = true;
      # The portfolio rate-limits logins on the last X-Forwarded-For hop, and
      # Caddy appends the Cloudflare PoP (a trusted proxy) there; overwrite it
      # with the resolved client address instead. It is reached only over
      # https, and the app trusts X-Forwarded-Proto https alone: without it
      # every admin form POST fails Astro's origin check.
      config = ''
        reverse_proxy ${self.lib.serviceAddress config.networking.hostName "portfolio"}:${toString port} {
          header_up X-Forwarded-For {client_ip}
          header_up X-Forwarded-Proto https
        }
      '';
    };
  };

  nixos.modules.portfolio = {
    config,
    lib,
    pkgs,
    ...
  }: {
    imports = [inputs.portfolio.nixosModules.default];

    sops.secrets."portfolio/admin-password-hash".sopsFile = ./secrets.yaml;

    services.portfolio = {
      enable = true;
      package = inputs.portfolio.packages.${pkgs.stdenv.hostPlatform.system}.portfolio;
      # Reached from Caddy on the edge node; the firewall keeps it off the
      # public interface.
      host = "0.0.0.0";
      inherit port stateDir;
      trustedProxies = [(self.lib.serviceAddress config.networking.hostName "caddy")];
      siteUrl = "https://${siteHostname}";
      blogUrl = "https://${blogHostname}";
      learnUrl = "https://${learnHostname}";
      # The lectures are a public repository pinned as a flake input: a
      # store path, read-only, with nothing private in it.
      learnContentDirs = [inputs.learn-content];
      adminPasswordHashFile = config.sops.secrets."portfolio/admin-password-hash".path;
    };

    backups.jobs.portfolio = {
      schedule = {
        onCalendar = "00/12:00";
        randomizedDelaySec = "1h";
      };
      # An online copy: after a restart the first visitor waits half a minute.
      # mode=rw: a missing database is an error, not a new empty one.
      pauseUnits = [];
      prepareCommand = ''
        rm -f ${stateDir}/backup.db
        ${pkgs.util-linux}/bin/runuser -u ${config.services.portfolio.user} -- ${lib.getExe pkgs.sqlite} 'file:${database}?mode=rw' "VACUUM INTO '${stateDir}/backup.db'"
      '';
    };
    services.restic.backups.portfolio.exclude = ["${database}*"];

    # The site is its owner's unreviewed code: it answers the edge and reaches nothing else.
    systemd.services.portfolio.serviceConfig = {
      IPAddressDeny = "any";
      IPAddressAllow = [(self.lib.serviceAddress config.networking.hostName "caddy")];
    };
  };
}
