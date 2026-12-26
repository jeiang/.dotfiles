{self, ...}: {
  # pi's mac_apps tool sees and operates Mac apps through it. A cask, since macOS ties the Accessibility
  # and Screen Recording rights to the signed app in /Applications.
  darwin.modules.workstation = {pkgs, ...}: {
    homebrew.casks = ["cuadriver"];

    hjem.users.${self.lib.facts.userName}.files.".cua/config.toml".source =
      (pkgs.formats.toml {}).generate "cua-config.toml" {telemetry.enabled = "off";};
  };
}
