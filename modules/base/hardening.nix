{lib, ...}: let
  # Protocols no host uses, which any local user can make the kernel load.
  unusedModules = ["af_alg" "algif_aead" "algif_hash" "algif_skcipher" "algif_rng" "tls" "esp4" "esp6" "rxrpc" "sctp" "tipc" "rds"];
in {
  nixos.modules = {
    base = {
      boot = {
        # boot.blacklistedKernelModules only stops loading by alias; the kernel asks for some of these by name.
        kernelParams = ["module_blacklist=${lib.concatStringsSep "," unusedModules}"];

        kernel.sysctl = {
          "dev.tty.ldisc_autoload" = 0;
          "fs.protected_fifos" = 2;
          "fs.protected_regular" = 2;
          "kernel.dmesg_restrict" = 1;
          "kernel.kptr_restrict" = 2;
          "kernel.oops_limit" = 100;
          "kernel.unprivileged_bpf_disabled" = 1;
          "net.core.bpf_jit_harden" = 2;
          "net.ipv4.conf.all.accept_redirects" = 0;
          "net.ipv4.conf.default.accept_redirects" = 0;
          "net.ipv6.conf.all.accept_redirects" = 0;
          "net.ipv6.conf.default.accept_redirects" = 0;
          "net.ipv4.conf.all.send_redirects" = 0;
          "net.ipv4.conf.default.send_redirects" = 0;
        };
      };

      # NetBird puts its own accepts into this chain, so its routes still forward.
      networking.firewall.filterForward = true;
    };

    # Only on the servers: games and debuggers on artemis need io_uring, 32-bit programs and ptrace.
    legion = {config, ...}: {
      boot = {
        # The lock below refuses every later load, so what NetBird, nftables, zram and ss ask for loads at boot.
        kernelModules = lib.mkIf config.security.lockKernelModules [
          "nf_conntrack_netlink"
          "nf_log_syslog"
          "nft_chain_nat"
          "nft_ct"
          "nft_fib_inet"
          "nft_limit"
          "nft_log"
          "nft_masq"
          "nft_nat"
          "nft_redir"
          "nft_reject_inet"
          "tcp_diag"
          "tun"
          "udp_diag"
          "wireguard"
          "zram"
        ];
        kernelParams = [
          "debugfs=off"
          "ia32_emulation=0"
          "init_on_free=1"
          "page_alloc.shuffle=1"
          "slab_nomerge"
          "vsyscall=none"
        ];
        kernel.sysctl = {
          "kernel.io_uring_disabled" = 2;
          "kernel.yama.ptrace_scope" = 2;
        };
      };

      security = {
        # One node until it has come through a NetBird update and a reboot.
        lockKernelModules = config.networking.hostName == "peria";
        protectKernelImage = true;
        wrappers = lib.genAttrs ["newgidmap" "newgrp" "newuidmap" "sg" "su"] (_: {enable = false;});
      };

      # A core dump of Caddy holds its TLS keys and API tokens.
      systemd.coredump.settings.Coredump = {
        ProcessSizeMax = 0;
        Storage = "none";
      };

      services.resolved.settings.Resolve = {
        LLMNR = false;
        MulticastDNS = false;
      };
    };
  };
}
