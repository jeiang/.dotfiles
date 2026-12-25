{
  darwin.modules.workstation = {pkgs, ...}: {
    environment.systemPackages = with pkgs; [
      discord
      iina
      # bash 5.3's read -n crashes on Mach-O bytes in a UTF-8 locale, and the Qt wrapper reads every executable in the bundle.
      ((prismlauncher.override {jdks = [jdk25];}).overrideAttrs (_: {LC_ALL = "C";}))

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
