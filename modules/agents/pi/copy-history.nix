{self, ...}: let
  user = self.lib.facts.userName;
  # In the home directory of artemis, inside a directory that it persists.
  copy = "Documents/pi-history";
in {
  darwin.modules.workstation = {
    lib,
    pkgs,
    ...
  }: {
    launchd.user.agents.copy-pi-history = {
      # Without --delete, so that losing the digests here does not empty the copy. While Bitwarden is locked there is no key: the next run copies what this one could not.
      script = ''
        export SSH_AUTH_SOCK="$HOME/${self.lib.sshAgentSocket}"
        ${lib.getExe pkgs.rsync} -a "$HOME/${self.lib.piHome}/history/" ${user}@artemis.${self.lib.netbirdDnsDomain}:${copy}
      '';
      serviceConfig = {
        ProcessType = "Background";
        StartCalendarInterval = [
          {
            Hour = 13;
            Minute = 30;
          }
        ];
      };
    };
  };

  nixos.modules.artemis = {config, ...}: let
    inherit (config.users.users.${user}) home group;
  in {
    # The backup fails on a missing path, and the first copy comes later.
    systemd.tmpfiles.settings.pi-history."${home}/${copy}".d = {
      inherit user group;
      mode = "0700";
    };
    backups.persist.homePaths = [copy];
  };
}
