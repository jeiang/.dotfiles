{
  inputs,
  self,
  ...
}: {
  darwin.modules.workstation = {
    config,
    lib,
    pkgs,
    ...
  }: let
    user = lib.escapeShellArg config.system.primaryUser;
  in {
    system.activationScripts.extraActivation.text = self.lib.installSignedApp {
      app = "${inputs.mac-toolkit.packages.${pkgs.stdenv.hostPlatform.system}.mac-toolkit}/Applications/mac-toolkit.app";
      identity = config.programs.nanolight.codesignIdentity;
      onInstall = ''launchctl kickstart -k "gui/$(id -u -- ${user})/${config.launchd.user.agents.mac-toolkit.serviceConfig.Label}" || true'';
    };

    launchd.user.agents.mac-toolkit.serviceConfig = {
      ProgramArguments = ["/Applications/mac-toolkit.app/Contents/MacOS/mac-toolkit"];
      # libmalloc's compact mode, which macOS gives its own agents.
      EnvironmentVariables.MallocSpaceEfficient = "1";
      RunAtLoad = true;
      LimitLoadToSessionType = "Aqua";
      ProcessType = "Interactive";
    };
  };
}
