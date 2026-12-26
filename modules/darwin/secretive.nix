{self, ...}: {
  flake.lib = {
    # In the home directory.
    sshAgentSocket = "Library/Containers/com.maxgoedjen.Secretive.SecretAgent/Data/socket.ssh";
    # The public half of a key that cannot leave zakkart's Secure Enclave.
    sshAgentKey = "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBCr103wNes7szJZzWQ5i1bAS1zg0fm6s6jayYFEmxdeEN5S9iH5X9N1kNrfZY1VYnjNjNR2sQOHc5FlgjQ/JUp9/K/o1zrw1zwINEwRHUbcIcFkNwbhmQlw3EyMercJsWQ== zakkart";
  };

  darwin.modules.workstation = {
    lib,
    pkgs,
    ...
  }: {
    environment.systemPackages = [pkgs.secretive];

    # Once an update replaces the app, the running agent never answers again, and every ssh hangs (maxgoedjen/secretive#904).
    system.activationScripts.postActivation.text = lib.mkAfter ''
      launchctl kickstart -k "gui/$(id -u -- ${self.lib.facts.userName})/com.maxgoedjen.Secretive.SecretAgent" || true
    '';
  };
}
