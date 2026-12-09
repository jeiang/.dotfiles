{
  self,
  config,
  ...
}: let
  inherit (config.darwin) modules;
  name = "zakkart";
in {
  darwin.configurations.${name}.module = {
    imports = [modules.base modules.workstation];

    networking = {
      hostName = name;
      computerName = name;
    };

    nixpkgs.hostPlatform = "aarch64-darwin";

    # noel works on this Mac as the operator, only from the mesh, until expiry-time.
    users.users.${self.lib.facts.userName}.openssh.authorizedKeys.keys = [
      ''expiry-time="20270108",from="${self.lib.netbirdMeshCidrv4},${self.lib.netbirdMeshCidrv6}" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICoQAa4hpO8SZShNdwYUDjZlGMI37CuVUP0B7ZqllYUQ kwinch-omp-agent@DESKTOP-IFUACPU''
    ];
  };
}
