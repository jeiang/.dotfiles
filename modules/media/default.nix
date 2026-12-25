{self, ...}: let
  mediaDir = "/var/lib/media";
  importDir = "${mediaDir}/import";
  group = "media";
in {
  flake.lib = {
    inherit mediaDir;
    mediaGroup = group;
    mediaDownloadDir = "${mediaDir}/downloads";
    mediaImportDir = importDir;
  };

  nixos.modules.media = {lib, ...}: {
    persistence.directories = [
      {
        directory = mediaDir;
        inherit group;
      }
    ];

    # The operator copies files into the library and tidies it by hand.
    users = {
      groups.${group} = {};
      users.${self.lib.facts.userName}.extraGroups = [group];
    };

    # setgid keeps every file in the media group; the tree is world-readable.
    systemd.tmpfiles.settings.media = lib.genAttrs [mediaDir importDir "${mediaDir}/movies" "${mediaDir}/tv"] (_: {
      d = {
        user = "root";
        inherit group;
        mode = "2775";
      };
    });
  };
}
