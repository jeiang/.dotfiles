{
  self,
  inputs,
  ...
}: {
  darwin.modules.workstation = {config, ...}: {
    imports = [inputs.nix-homebrew.darwinModules.nix-homebrew];

    nix-homebrew = {
      enable = true;
      enableRosetta = false;
      user = self.lib.facts.userName;
      mutableTaps = false;
      # Pin Homebrew itself rather than trusting nix-homebrew's bundled default.
      package = inputs.homebrew-brew;
      taps."homebrew/homebrew-cask" = inputs.homebrew-cask;
      # nix-homebrew sets this only beside a homebrew-core tap. Without it, brew takes casks from its live API and ignores the pinned tap.
      extraEnv.HOMEBREW_NO_INSTALL_FROM_API = "1";
    };

    homebrew = {
      enable = true;
      taps = builtins.attrNames config.nix-homebrew.taps;

      onActivation = {
        autoUpdate = false;
        upgrade = true;
        cleanup = "zap";
      };

      # Install Bitwarden, Xcode and Word manually from the App Store; keep them out of casks.
      casks = [
        "helium-browser"
        "steam"
      ];
    };
  };
}
