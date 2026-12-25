{
  self,
  inputs,
  ...
}: {
  shared.modules = {
    base = {pkgs, ...}: let
      system = pkgs.stdenv.hostPlatform.system;
    in {
      environment.systemPackages = [
        self.packages.${system}.ouch
        self.packages.${system}.erdtree
        pkgs.duf
        pkgs.fd
        pkgs.procs
        pkgs.ripgrep
      ];
      environment.pathsToLink = ["/share/fish"];
    };

    workstation = {pkgs, ...}: let
      system = pkgs.stdenv.hostPlatform.system;
    in {
      environment.systemPackages = [
        self.packages.${system}.helix
        self.packages.${system}.git
        self.packages.${system}.difft
        pkgs.gh
        pkgs.glow
        pkgs.hyperfine
        pkgs.tokei
      ];
    };
  };

  nixos.modules = {
    base = {pkgs, ...}: {
      environment.systemPackages = with pkgs; [
        dig
        file
      ];
      # trippy needs cap_net_raw for its raw-socket tracing; the module wraps `trip` with it.
      programs.trippy.enable = true;
    };

    legion = {pkgs, ...}: {
      environment.systemPackages = [
        self.packages.${pkgs.stdenv.hostPlatform.system}.helix-server
        self.packages.${pkgs.stdenv.hostPlatform.system}.git-minimal
        pkgs.btop
      ];
    };

    workstation = {
      pkgs,
      lib,
      ...
    }: let
      ripper = inputs.ripper.packages.${pkgs.stdenv.hostPlatform.system}.default;
    in {
      environment.systemPackages = with pkgs; [
        ripper
        # fish sources share/fish/vendor_conf.d from every XDG_DATA_DIRS entry, which includes the system profile.
        (writeTextDir "share/fish/vendor_conf.d/trash.fish" ''
          status is-interactive; and alias trash rip
        '')
      ];

      # rip's zsh completions live under share/zsh, which NixOS doesn't link into the profile by default.
      environment.pathsToLink = ["/share/zsh"];

      systemd.user.timers.rip-empty = {
        wantedBy = ["timers.target"];
        timerConfig = {
          OnCalendar = "daily";
          Persistent = true;
        };
      };
      systemd.user.services.rip-empty = {
        description = "Permanently delete trashed items older than 30 days";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${lib.getExe ripper} empty --older-than 30d -y";
        };
      };
    };
  };

  darwin.modules.base = {pkgs, ...}: {
    environment.systemPackages = with pkgs; [
      age-plugin-se
      age-plugin-yubikey
      # macOS ships openrsync, which lacks many of rsync's options.
      rsync
      trippy
    ];

    # macOS lets any user trace, but trip asks for root unless told.
    hjem.users.${self.lib.facts.userName}.files.".config/trippy/trippy.toml".text = ''
      [trippy]
      unprivileged = true
    '';
  };
}
