{self, ...}: {
  flake.lib.deployUser = "deploy";

  nixos.modules.base = {pkgs, ...}: {
    users = {
      groups.${self.lib.deployUser} = {};
      users.${self.lib.deployUser} = {
        isSystemUser = true;
        group = self.lib.deployUser;
        home = "/var/empty";
        createHome = false;
        hashedPassword = "!";
        shell = pkgs.bashInteractive;
        openssh.authorizedKeys.keys = [
          "restrict ${self.lib.sshAgentKey}"
          "restrict ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGEDR/RgCI/ULKL6ywYbmeqvU5BfjpmMnOieuQ66XlX+ legion-deploy"
        ];
      };
    };

    nix.settings.trusted-users = [self.lib.deployUser];

    security.sudo.extraRules = [
      {
        users = [self.lib.deployUser];
        runAs = "root";
        commands = [
          {
            command = "/nix/store/*/activate-rs";
            options = ["NOPASSWD"];
          }
          # deploy-rs magic rollback confirms via `sudo rm /tmp/deploy-rs-canary-<hash>`; without NOPASSWD the confirmation times out and every deploy rolls back.
          {
            command = "/run/current-system/sw/bin/rm /tmp/deploy-rs-canary-*";
            options = ["NOPASSWD"];
          }
        ];
      }
    ];
  };
}
