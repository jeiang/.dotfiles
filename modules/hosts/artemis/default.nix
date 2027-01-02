{
  inputs,
  self,
  config,
  ...
}: let
  inherit (config.nixos) modules;
in {
  flake.deploy.nodes.artemis = {
    hostname = "artemis.${self.lib.netbirdDnsDomain}";
    sshUser = self.lib.deployUser;
    sudo = "sudo -u";
    profiles.system = {
      user = "root";
      path = inputs.deploy-rs.lib.x86_64-linux.activate.nixos self.nixosConfigurations.artemis;
    };
  };

  nixos.configurations.artemis.module = {
    imports = with modules; [base workstation impermanence gaming media artemis];
  };

  nixos.modules.artemis = {pkgs, ...}: let
    originalKernel = inputs.nix-cachyos-kernel.legacyPackages.x86_64-linux.linux-cachyos-latest;
    kernel = originalKernel.override {
      pname = "linux-cachyos-bore-lto-zen4";
      processorOpt = "zen4";
      cpusched = "bore";
      lto = "full";
    };
  in {
    imports = [
      self.diskoConfigurations.artemis
    ];

    persistence = {
      files = [
        "/etc/machine-id"
        "/var/lib/systemd/random-seed"
        self.lib.hostKeyPath
        "${self.lib.hostKeyPath}.pub"
      ];
      directories = [
        "/var/lib/nixos"
        # Persistent=true timers' last-trigger stamps, for catch-up after a reboot.
        "/var/lib/systemd/timers"
        # State of services with DynamicUser. systemd refuses the directory unless it is 0700.
        {
          directory = "/var/lib/private";
          mode = "0700";
        }
      ];

      data.directories = [
        "Desktop"
        "Documents"
        "Downloads"
        "Pictures"
        "Videos"
        "Music"
        "Projects"
        "Games"
        ".local/share/Trash"
        {
          directory = ".ssh";
          mode = "0700";
        }
      ];
      cache.directories = [
        # Mesa's default (multi-file, no MESA_DISK_CACHE_DATABASE) shader cache dir.
        ".cache/mesa_shader_cache"
      ];
    };

    # Host identity: a rebuilt artemis keeps its sops key.
    backups.persist.paths = [(dirOf self.lib.hostKeyPath)];
    backups.persist.homePaths = [".ssh"];

    boot = {
      loader.systemd-boot = {
        enable = true;
        # Editing an entry gives a root shell to whoever is at the keyboard.
        editor = false;
        consoleMode = "max";
        bootCounting = {
          enable = true;
          tries = 2;
        };
      };
      kernelParams = [
        # Let amdgpu attempt an engine reset instead of leaving the GPU wedged until reboot.
        "amdgpu.gpu_recovery=1"
        # Raphael iGPU's PSP rejects SETUP_TMR (0x80000306) on some boots, killing the amdgpu probe and deadlocking udev; stubbing the display function (19:00.0 only) removes the trigger.
        "pci-stub.ids=1002:164e"
        # A hung task or a stuck CPU can leave PID 1 feeding the watchdog; panic so the box reboots and spends its boot try.
        "panic=10"
        "hung_task_panic=1"
        "softlockup_panic=1"
        "nmi_watchdog=panic"
        # CachyOS builds this to start off; with it a panic leaves its log in the EFI variables, and the next boot moves it to the journal.
        "efi_pstore.pstore_disable=0"
        # Initrd emergency mode panics instead of waiting at sulogin.
        "boot.panic_on_fail"
        # The SSD on the second port of this AHCI controller is dead and the kernel retries it without end; remove once it is unplugged.
        "ahci.mask_port_map=0000:17:00.0=0xd"
        # CachyOS builds zswap to start on; in front of zram it would compress every page twice.
        "zswap.enabled=0"
      ];
      # pci-stub takes the iGPU here, before udev loads amdgpu from the root filesystem.
      initrd.kernelModules = ["pci-stub" "sp5100_tco"];
      initrd.systemd.settings.Manager.RuntimeWatchdogSec = "30s";
      kernelPackages = let
        helpers = pkgs.callPackage "${inputs.nix-cachyos-kernel.outPath}/helpers.nix" {};
      in
        helpers.kernelModuleLLVMOverride (pkgs.linuxKernel.packagesFor kernel);
    };
    environment = {
      systemPackages = [pkgs.btop-rocm];
      variables = {
        AMD_VULKAN_ICD = "RADV";
        MESA_SHADER_CACHE_MAX_SIZE = "12G";
      };
    };
    networking = {
      hostName = "artemis";
      useNetworkd = true;
      nftables.enable = true;
      # The rescue tunnel must not depend on networkd.
      wireguard.useNetworkd = false;
      # nixpkgs#415213: applying the WoL policy is flaky -- verify with `ethtool enp16s0 | grep Wake-on` after deploys.
      interfaces.enp16s0.wakeOnLan.enable = true;
      firewall.interfaces.enp16s0.allowedUDPPorts = [5353];
    };
    systemd.network.networks."40-enp16s0" = {
      # The HomeKit Wake-on-LAN Switch resolves artemis.local over mDNS before pinging it.
      networkConfig.MulticastDNS = true;
      # The router knows the machine by its MAC address.
      dhcpV4Config.ClientIdentifier = "mac";
      # networkd's default would put the MAC address into every IPv6 address.
      ipv6AcceptRAConfig.Token = "prefixstable";
    };
    # facter detects the board's Bluetooth controller and defaults this on; nothing pairs to it.
    hardware.bluetooth.enable = false;

    systemd = {
      # Builds have reached 44 GB; under memory pressure they go before the game server does.
      services.nix-daemon.serviceConfig.ManagedOOMMemoryPressure = "kill";
      # BIOS must also be set to "Restore AC Power Loss: Power On" -- firmware setting, not expressible here.
      settings.Manager = {
        # systemd feeds the watchdog every half of this time, and the kernel needs up to 28 seconds to panic on a stuck CPU; a reset before that loses the panic's log.
        RuntimeWatchdogSec = "90s";
        RebootWatchdogSec = "10min";
      };
      targets = {
        sleep.enable = false;
        suspend.enable = false;
        hibernate.enable = false;
        hybrid-sleep.enable = false;
      };
    };

    sops.secrets."netbird/setup-key".sopsFile = ./secrets.yaml;

    # Grouped in one attrset: statix W20 fires on a third top-level `services.*` key.
    services = {
      # No screen reader on a headless box.
      speechd.enable = false;

      # The CGNAT leaves no IPv4 inbound and the ISP passes IPv6, so the default
      # openFirewall puts 22 on the internet. The mesh carries deploys instead.
      openssh.openFirewall = false;
    };

    nixpkgs.hostPlatform = "x86_64-linux";
    system.stateVersion = "25.05";
  };
}
