{
  self,
  lib,
  ...
}: let
  target = self.lib.netbirdPeers.artemis;
  factorioEnabled = self.nixosConfigurations.artemis.config.services.factorio.enable;
  gamePorts =
    [
      {
        port = self.lib.minecraftJavaPort;
        proto = "tcp";
      }
      {
        port = self.lib.minecraftBedrockPort;
        proto = "tcp";
      }
      {
        port = self.lib.minecraftBedrockPort;
        proto = "udp";
      }
    ]
    ++ lib.optional factorioEnabled {
      port = self.lib.factorioPort;
      proto = "udp";
    };
in {
  # The proxy forwards to artemis over the mesh.
  netbird.meshFlows.game-ingress = gamePorts;

  legion.services.game-ingress = {
    node = "ricklent";
    module = "game-ingress";
    units = ["nginx"];
    # UDP game traffic cannot pass the Cloudflare proxy.
    publicHostnames = ["mc.jeiang.dev"] ++ lib.optional factorioEnabled "factorio.jeiang.dev";
    publicPorts = gamePorts;
  };

  nixos.modules.game-ingress = {
    config,
    lib,
    ...
  }: let
    node = self.lib.legionNodes.${config.networking.hostName};
  in {
    # Separate sockets bridge both public address families to the IPv4-only mesh;
    # replies return through the proxy, without a public route into the mesh.
    services.nginx = {
      enable = true;
      streamConfig =
        lib.concatMapStringsSep "\n" ({
          port,
          proto,
        }: let
          portString = toString port;
          udp = lib.optionalString (proto == "udp") " udp reuseport";
        in ''
          server {
            listen ${node.publicIPv4}:${portString}${udp};
            listen [${node.publicIPv6}]:${portString}${udp};
            proxy_pass ${target}:${portString};
            proxy_timeout 10m;
          }
        '')
        gamePorts;
    };

    systemd.services.nginx = {
      wants = ["network-online.target"];
      after = ["network-online.target"];
    };
  };
}
