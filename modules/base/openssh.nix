{
  self,
  lib,
  ...
}: let
  # PQ hybrids first, then plain X25519 for clients without PQ support (Rex mobile); host and user keys stay ed25519.
  kexAlgorithms = ["mlkem768x25519-sha256" "sntrup761x25519-sha512" "sntrup761x25519-sha512@openssh.com" "curve25519-sha256" "curve25519-sha256@libssh.org"];
  # CTR ciphers and the plain hmac-sha2-256 MAC are for Rex mobile, whose SSH stack takes no AEAD cipher.
  ciphers = ["chacha20-poly1305@openssh.com" "aes256-gcm@openssh.com" "aes256-ctr" "aes128-ctr"];
  macs = ["hmac-sha2-256-etm@openssh.com" "hmac-sha2-512-etm@openssh.com" "hmac-sha2-256" "hmac-sha2-512"];
  cryptoConfig = ''
    KexAlgorithms ${lib.concatStringsSep "," kexAlgorithms}
    Ciphers ${lib.concatStringsSep "," ciphers}
    MACs ${lib.concatStringsSep "," macs}
  '';
in {
  flake.lib.hostKeyPath = "/etc/ssh/ssh_host_ed25519_key";

  nixos.modules.base = {
    config,
    lib,
    pkgs,
    ...
  }: let
    # Succeeds only inside an sshd logind session of the user asking to elevate. sshd accepts
    # nothing but public keys, so that session proves the key; a console or desktop session falls
    # through to the password.
    sshSession = pkgs.writeShellScript "pam-ssh-session" ''
      session=$(${lib.getExe' pkgs.gnused "sed"} -n 's|^0::.*/session-\([^/]*\)\.scope$|\1|p' /proc/self/cgroup)
      [ -n "$session" ] || exit 1
      show() { ${config.systemd.package}/bin/loginctl show-session "$session" --value -p "$1"; }
      [ "$(show Remote)" = yes ] && [ "$(show Service)" = sshd ] && [ "$(show Name)" = "$PAM_USER" ]
    '';
  in {
    services.openssh = {
      enable = true;
      hostKeys = [
        {
          type = "ed25519";
          path = self.lib.hostKeyPath;
        }
      ];
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
        AllowUsers = [self.lib.facts.userName self.lib.deployUser];
        KexAlgorithms = kexAlgorithms;
        Ciphers = ciphers;
        Macs = macs;
        # Only bots try a name outside AllowUsers; refuse such an address for ten minutes.
        PerSourcePenalties = "invaliduser:600";
      };
    };

    programs.ssh = {inherit kexAlgorithms ciphers macs;};

    security = {
      pam.services.sudo.rules.auth.ssh-session = {
        order = config.security.pam.services.sudo.rules.auth.unix.order - 10;
        control = "sufficient";
        modulePath = "${pkgs.linux-pam}/lib/security/pam_exec.so";
        args = ["quiet" "${sshSession}"];
      };

      # Rex sessions never satisfy the rule above, so one password covers every session of the user on the host for two hours.
      # noninteractive_auth: `sudo -n`, as agent commands over ssh run it, still tries the rule above; a password prompt still fails.
      sudo.extraConfig = ''
        Defaults timestamp_type=global
        Defaults timestamp_timeout=120
        Defaults noninteractive_auth
      '';
    };
  };

  darwin.modules.base = {
    # sshd and ssh keep the first value they read, so this sorts before 100-macos.conf, which includes Apple's crypto.conf.
    environment.etc = {
      "ssh/sshd_config.d/050-crypto.conf".text = cryptoConfig;
      "ssh/ssh_config.d/050-crypto.conf".text = cryptoConfig;
    };

    # Turns on Remote Login, for Rex and ssh from the iPhone over the mesh.
    services.openssh = {
      enable = true;
      extraConfig = ''
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        PermitRootLogin no
        AllowUsers ${self.lib.facts.userName}
      '';
    };

    # One connection per host and user carries every session, so agent tools stop opening a login per command.
    programs.ssh.extraConfig = ''
      Host *.jeiang.vpn *.svr.jeiang.dev
        ControlMaster auto
        ControlPath ~/.ssh/cm-%C
        ControlPersist 10m
    '';
  };

  nixos.modules.artemis.monitoredUnits = ["sshd.service"];
}
