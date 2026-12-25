{self, ...}: {
  # Every program reads a compressed file as usual, and pi appending to one expands it.
  darwin.modules.workstation = {
    lib,
    pkgs,
    ...
  }: {
    launchd.user.agents.compress-pi-sessions = {
      # macOS's find, because GNU find has no -flags. A running command holds its .err file open, and replacing that file would lose what it writes next.
      script = ''
        /usr/bin/find "$HOME/${self.lib.piHome}/sessions" -name scratch -prune -o \
          -type f \( -mtime +7d -o -mtime +1d ! -name '*.err' \) ! -empty ! -flags +compressed ! -name 'events.sqlite*' -print0 |
          /usr/bin/xargs -0 ${lib.getExe pkgs.applesauce} -q compress --verify
      '';
      serviceConfig = {
        ProcessType = "Background";
        StartCalendarInterval = [
          {
            Hour = 13;
            Minute = 0;
          }
        ];
      };
    };
  };
}
