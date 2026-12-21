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
      taps = {
        "homebrew/homebrew-core" = inputs.homebrew-core;
        "homebrew/homebrew-cask" = inputs.homebrew-cask;
      };
    };

    homebrew = {
      enable = true;
      taps = builtins.attrNames config.nix-homebrew.taps;

      onActivation = {
        autoUpdate = false;
        upgrade = true;
        cleanup = "zap";
      };

      # Install Bitwarden, Wipr 2, Xcode, Yubico Authenticator and Office manually from the App Store; keep them out of casks.
      casks = [
        "helium-browser"
        "gimp"
        "whatsapp"
        "steam"
        "notion-calendar"
      ];
    };
  };
}
