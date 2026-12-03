{self, ...}: let
  service = "netbird";
in {
  flake.lib.netbirdUnit = "${service}.service";

  nixos.modules = {
    base = {
      config,
      pkgs,
      ...
    }: {
      services.netbird = {
        enable = true;
        package = self.packages.${pkgs.stdenv.hostPlatform.system}.netbird;
        useRoutingFeatures = "both";
        clients.default = {
          service.name = service;
          config = let
            urlConfig = {
              Scheme = "https";
              Opaque = "";
              User = null;
              Host = "${self.lib.netbirdDomain}:443";
              Path = "";
              RawPath = "";
              OmitHost = false;
              ForceQuery = false;
              RawQuery = "";
              Fragment = "";
              RawFragment = "";
            };
          in {
            ManagementURL = urlConfig;
            AdminUrl = urlConfig;
            # Off so mesh :22 reaches the real sshd: netbird's embedded SSH
            # server has a crippled PATH/env that breaks deploy-rs remote builds.
            ServerSSHAllowed = false;
            # Post-quantum preshared keys over the tunnel; permissive keeps peers without Rosenpass (phones, the proxy) on plain WireGuard.
            RosenpassEnabled = true;
            RosenpassPermissive = true;
          };

          login = {
            enable = true;
            setupKeyFile = config.sops.secrets."netbird/setup-key".path;
          };
        };
      };

      networking.firewall.trustedInterfaces = [
        config.services.netbird.clients.default.interface
      ];

      monitoredUnits = [self.lib.netbirdUnit "${service}-login.service"];

      # The NetBird peer keeps the address the flake hardcodes.
      persistence.directories = ["/var/lib/netbird"];
      backups.persist.paths = ["/var/lib/netbird"];
    };
  };
}
