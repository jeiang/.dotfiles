{
  config,
  self,
  inputs,
  ...
}: let
  inherit (config.darwin) modules;
  name = "zakkart";
  address = self.lib.netbirdPeers.artemis;
  port = toString self.lib.nanoGameStreamerPort;
  user = self.lib.facts.userName;
in {
  darwin.configurations.${name}.module = {
    imports = [
      modules.base
      modules.workstation
      inputs.nanogamestreamer.darwinModules.default
    ];

    programs.nanogamestreamer = {
      enable = true;
      settings = {
        endpoint = "${address}:${port}";
        profile = "balanced";
        pairing_file = "/Users/${user}/Library/Application Support/NanoGameStreamer/pairing/server.pem";
      };
    };

    networking = {
      hostName = name;
      computerName = name;
    };

    nixpkgs.hostPlatform = "aarch64-darwin";
  };
}
