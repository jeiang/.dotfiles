{
  self,
  inputs,
  ...
}: let
  hostname = "bbbr.jeiang.dev";
  port = 8787;
in {
  legion.services.bbbr = {
    node = "alda";
    module = "bbbr";
    units = ["bbbr"];
    ports.app = port;
    publicHostnames = [hostname];
  };

  lookout.checks.BBBR = {
    url = "https://${hostname}";
    body = "BBBR";
  };

  nixos.modules.edge = {config, ...}: {
    edge.sites.${hostname} = {
      content = true;
      config = "reverse_proxy ${self.lib.serviceAddress config.networking.hostName "bbbr"}:${toString port}";
    };
  };

  nixos.modules.bbbr = {
    config,
    pkgs,
    ...
  }: {
    imports = [inputs.bbbr.nixosModules.default];

    sops.secrets."bbbr/mapkit".sopsFile = ./secrets.yaml;

    services.bbbr = {
      enable = true;
      package = inputs.bbbr.packages.${pkgs.stdenv.hostPlatform.system}.bbbr;
      # Caddy reaches the app over the private interface, so the loopback-only
      # default would not answer it.
      bind = "0.0.0.0";
      inherit port;
      mapkit = {
        teamId = "P5U52CGYGW";
        keyId = "3AN87MYXV7";
        keyFile = config.sops.secrets."bbbr/mapkit".path;
        origin = "https://${hostname}";
      };
    };

    # The module's own address families are narrower.
    systemd.services.bbbr.serviceConfig = removeAttrs self.lib.sandbox ["RestrictAddressFamilies"] // {CapabilityBoundingSet = [""];};
  };
}
