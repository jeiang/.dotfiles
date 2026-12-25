{
  nixos.modules.workstation = {pkgs, ...}: {
    environment.systemPackages = [pkgs.bitwarden-cli];

    # Holds the login, so a reboot asks only to unlock the vault.
    persistence.data.directories = [
      {
        directory = ".config/Bitwarden CLI";
        mode = "0700";
      }
    ];
  };
}
