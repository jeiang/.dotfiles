{self, ...}: {
  darwin.modules.workstation = {pkgs, ...}: let
    wrapped = self.packages.${pkgs.stdenv.hostPlatform.system};
  in {
    # Ghostty.app ignores the wrapper's --config-file flag when launched from
    # the Dock or a launcher, so the same config is installed at the XDG path.
    hjem.users.${self.lib.facts.userName}.files.".config/ghostty/config".source = wrapped.ghostty-config;

    environment.systemPackages = with pkgs; [
      discord
      iina
      # bash 5.3's read -n crashes on Mach-O bytes in a UTF-8 locale, and the Qt wrapper reads every executable in the bundle.
      ((prismlauncher.override {jdks = [jdk25];}).overrideAttrs (_: {LC_ALL = "C";}))
      wrapped.ghostty

      bat
      btop
      defaultbrowser
      ffmpeg
      gnupg
      pinentry_mac
      imagemagick
      megatools
      mole-cleaner
    ];
  };
}
