{
  darwin.modules.workstation = {pkgs, ...}: {
    environment.systemPackages = with pkgs; [
      discord
      iina

      btop
      ffmpeg
      gnupg
      pinentry_mac
      imagemagick
      mole-cleaner
    ];
  };
}
