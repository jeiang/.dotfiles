{
  darwin.modules.workstation = {pkgs, ...}: let
    # The launcher downloads the client and keeps it up to date in ~/Library; the rest of nixpkgs' package is a second client that the launcher never starts.
    discord-launcher = pkgs.runCommand "discord-launcher-${pkgs.discord.version}" {} ''
      mkdir -p $out/Applications
      cp -R ${pkgs.discord}/Applications/launcher/Discord.app $out/Applications
    '';
  in {
    environment.systemPackages = with pkgs; [
      discord-launcher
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
