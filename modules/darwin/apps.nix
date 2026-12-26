{
  darwin.modules.workstation = {pkgs, ...}: {
    environment.systemPackages = with pkgs; [
      discord
      iina
      openmw
      secretive

      btop
      ffmpeg
      gnupg
      pinentry_mac
      imagemagick
      mole-cleaner
    ];
  };
}
