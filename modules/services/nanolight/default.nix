{
  config,
  inputs,
  self,
  ...
}: let
  service = config.legion.services.nanolight-server;
  sopsFile = ./secrets.yaml;
in {
  legion.services.nanolight-server = {
    node = "zantark";
    module = "nanolight-server";
    units = ["nanolight-server"];
    ports.app = 8890;
    # The state is a merge of what the clients hold, and a client's first
    # sync with an empty server pushes its own, so it needs no backup.
  };

  nixos.modules.nanolight-server = {
    config,
    pkgs,
    ...
  }: let
    listenAddress = self.lib.serviceMeshAddress "nanolight-server";
  in {
    imports = [inputs.nanolight.nixosModules.server];

    services.nanolight-server = {
      enable = true;
      inherit listenAddress;
      port = service.ports.app;
      tokensFile = config.sops.secrets."nanolight/tokens".path;
    };
    systemd.services.nanolight-server.serviceConfig.ExecStartPre = self.lib.waitForAddress pkgs listenAddress;

    sops.secrets."nanolight/tokens" = {
      inherit sopsFile;
      restartUnits = ["nanolight-server.service"];
    };
  };

  darwin.modules.workstation = {config, ...}: {
    imports = [inputs.nanolight.darwinModules.default];

    programs.nanolight = {
      enable = true;
      # Xcode's Apple Development certificate, by SHA-1: keeps the Accessibility
      # grant across rebuilds. Signing also needs Apple's WWDR G3 intermediate.
      codesignIdentity = "BEFA7CA1803B0F13E47D3D32831AD134C97C1DE9";
      settings.sync = {
        url = "http://${self.lib.serviceMeshAddress "nanolight-server"}:${toString service.ports.app}";
        token_file = config.sops.secrets."nanolight/token".path;
      };
    };

    sops.secrets."nanolight/token" = {
      inherit sopsFile;
      owner = self.lib.facts.userName;
    };
  };
}
