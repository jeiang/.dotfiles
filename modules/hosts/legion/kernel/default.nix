{self, ...}: {
  nixos.modules.legion = {
    config,
    lib,
    pkgs,
    ...
  }:
    # One node until it has run on this kernel for a few weeks.
    lib.mkIf (config.networking.hostName == "zantark") {
      assertions = [
        {
          assertion = config.networking.firewall.enable -> config.networking.nftables.enable;
          message = "The Legion kernel has no iptables, so NixOS' default firewall would not start and every port would be open. Set networking.nftables.enable = true.";
        }
      ];

      boot = {
        kernelPackages = pkgs.linuxPackagesFor self.packages.${pkgs.stdenv.hostPlatform.system}.legion-kernel;
        # NixOS lists modules for its initrd, and this kernel has them built in.
        initrd.allowMissingModules = true;
      };
    };
}
