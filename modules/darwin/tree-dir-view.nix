{
  inputs,
  self,
  ...
}: {
  darwin.modules.workstation = {
    config,
    pkgs,
    ...
  }: {
    system.activationScripts.extraActivation.text = self.lib.installSignedApp {
      app = "${inputs.tree-dir-view.packages.${pkgs.stdenv.hostPlatform.system}.tree-dir-view}/Applications/tree-dir-view.app";
      identity = config.programs.nanolight.codesignIdentity;
      # It gets Full Disk Access, so no other program may load its code into it.
      signArgs = ["--options" "runtime" "--entitlements" "${inputs.tree-dir-view}/macos/tree-dir-view.entitlements"];
    };
  };
}
