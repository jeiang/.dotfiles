{self, ...}: {
  darwin.modules.base = {
    lib,
    pkgs,
    ...
  }: let
    packages = self.packages.${pkgs.stdenv.hostPlatform.system};
  in {
    services.netbird = {
      enable = true;
      package = packages.netbird;
    };
    launchd.daemons.netbird.serviceConfig.EnvironmentVariables = {
      # nix-darwin points NB_CONFIG at config.json; the daemon's existing identity is upstream's default profile.
      NB_CONFIG = lib.mkForce "/var/lib/netbird/default.json";
      # NetBird rotates its own file at 15 MB; nothing rotates what launchd collects.
      NB_LOG_FILE = lib.mkForce "/var/log/netbird/client.log";
    };

    environment.systemPackages = [packages.netbird-ui];
    # The app's own launch-at-login registers through SMAppService, which does not take this bundle: its linker signature does not bind the Info.plist.
    launchd.user.agents.netbird-ui.serviceConfig = {
      ProgramArguments = ["/Applications/Nix Apps/NetBird.app/Contents/MacOS/netbird-ui"];
      # macOS lets an ad hoc login item start one exact build, and notices another only when the plist changes: Nix dates every program 1970.
      EnvironmentVariables.NIX_PACKAGE = "${packages.netbird-ui}";
      RunAtLoad = true;
      ProcessType = "Interactive";
    };
  };
}
