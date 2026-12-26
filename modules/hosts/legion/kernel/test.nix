# The kernel on a disk, booted the way the servers boot: BIOS, GRUB, LVM and SCSI over virtio, in the form Hetzner's
# machines have it and in the old form of Linode's.
{
  inputs,
  self,
  ...
}: {
  perSystem = {
    lib,
    pkgs,
    system,
    ...
  }: {
    checks = lib.mkIf (system == "x86_64-linux") {
      legion-kernel = let
        keys = import (pkgs.path + "/nixos/tests/wireguard/snakeoil-keys.nix");
        mesh = own: peer: address: endpoint: {
          ips = ["${address}/24"];
          listenPort = 51820;
          inherit (keys.${own}) privateKey;
          peers = [
            {
              inherit (keys.${peer}) publicKey;
              allowedIPs = ["10.9.0.0/24"];
              inherit endpoint;
            }
          ];
        };
        dropPing = pkgs.runCommand "drop-ping.o" {nativeBuildInputs = [pkgs.llvmPackages.clang-unwrapped];} ''
          clang -target bpf -O2 -g -Wall -Werror -I${pkgs.libbpf}/include -I${pkgs.linuxHeaders}/include -c ${./drop-ping.bpf.c} -o $out
        '';

        server = inputs.nixpkgs.lib.nixosSystem {
          modules = [
            (pkgs.path + "/nixos/modules/testing/test-instrumentation.nix")
            ({config, ...}: {
              nixpkgs.pkgs = pkgs;
              boot = {
                kernelPackages = pkgs.linuxPackagesFor self.packages.${system}.legion-kernel;
                inherit (self.nixosConfigurations.zantark.config.boot) kernelParams;
                initrd = {
                  allowMissingModules = true;
                  services.lvm.enable = true;
                };
                loader = {
                  timeout = 1;
                  grub.device = "/dev/disk/target";
                };
              };
              fileSystems = {
                "/" = {
                  device = "/dev/pool/root";
                  fsType = "ext4";
                };
                "/boot" = {
                  device = "/dev/disk/by-label/BOOT";
                  fsType = "vfat";
                };
                "/mnt/volume" = {
                  device = "/dev/disk/by-label/volume";
                  fsType = "ext4";
                };
              };
              zramSwap.enable = true;
              networking = {
                hostName = "server";
                usePredictableInterfaceNames = false;
                useDHCP = false;
                nftables.enable = true;
                interfaces.eth0.ipv4.addresses = [
                  {
                    address = "192.168.1.9";
                    prefixLength = 24;
                  }
                ];
                firewall = {
                  allowedTCPPorts = [80];
                  allowedUDPPorts = [51820];
                };
                wireguard.interfaces.mesh0 = mesh "peer0" "peer1" "10.9.0.9" "192.168.1.1:51820";
              };
              services.caddy = {
                enable = true;
                virtualHosts.":80".extraConfig = "respond ok";
              };
              systemd = {
                settings.Manager.RuntimeWatchdogSec = "30s";
                services.confined = {
                  wantedBy = ["multi-user.target"];
                  serviceConfig = {
                    DynamicUser = true;
                    ProtectSystem = "strict";
                    PrivateNetwork = true;
                    PrivateTmp = true;
                    MemoryMax = "50M";
                    CPUQuota = "20%";
                    IPAddressDeny = "any";
                    RestrictNamespaces = true;
                    SystemCallFilter = "@system-service";
                    ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
                  };
                };
              };
              environment = {
                systemPackages = [pkgs.bpftools];
                etc."drop-ping.o".source = dropPing;
              };
              documentation.enable = false;
              system.stateVersion = config.system.nixos.release;
            })
          ];
        };
        installed = server.config.system.build.toplevel;
      in
        pkgs.testers.runNixOSTest {
          name = "legion-kernel";
          enableOCR = true;
          nodes = {
            installer = {
              virtualisation = {
                emptyDiskImages = [8192 256 256];
                memorySize = 3072;
                cores = 4;
                additionalPaths = [installed];
                writableStore = true;
              };
              nix.settings.substituters = lib.mkForce [];
              environment.systemPackages = [pkgs.parted pkgs.lvm2 pkgs.dosfstools];
              boot.kernelModules = ["dm-mod"];
            };
            peer = {
              networking = {
                firewall.enable = false;
                interfaces.eth1.ipv4.addresses = lib.mkForce [
                  {
                    address = "192.168.1.1";
                    prefixLength = 24;
                  }
                ];
                wireguard.interfaces.mesh0 = mesh "peer1" "peer0" "10.9.0.1" "192.168.1.9:51820";
              };
            };
          };
          testScript = ''
            installer.wait_for_unit("multi-user.target")
            installer.succeed(
                "mkfs.ext4 -q -L volume /dev/vdc",
                "parted -s /dev/vdb mklabel gpt mkpart bios 1MiB 2MiB set 1 bios_grub on mkpart boot fat32 2MiB 502MiB mkpart root 502MiB 100%",
                "udevadm settle",
                "mkfs.vfat -n BOOT /dev/vdb2",
                "pvcreate /dev/vdb3 && vgcreate pool /dev/vdb3 && lvcreate -y -n root -l 100%FREE pool",
                "mkfs.ext4 -q /dev/pool/root",
                "mkdir -p /mnt && mount /dev/pool/root /mnt && mkdir -p /mnt/boot && mount /dev/vdb2 /mnt/boot",
                "ln -sfn /dev/vdb /dev/disk/target",
                "nixos-install --root /mnt --system ${installed} --no-root-passwd --no-channel-copy --option substituters \"\" 2>&1",
                "umount -R /mnt && vgchange -an pool && sync",
            )
            installer.shutdown()
            peer.wait_for_unit("multi-user.target")

            def server(name, form, screen):
                disks = "".join(
                    f" -drive if=none,id=d{n},file={installer.state_dir}/empty{n}.qcow2,format=qcow2,cache=none -device scsi-hd,drive=d{n},bus=scsi0.0"
                    for n in (0, 1)
                )
                machine = create_machine(
                    f"${pkgs.qemu_test}/bin/qemu-system-x86_64 -machine q35,accel=kvm -cpu host -m 2048 -smp 2 -vga {screen}"
                    + f" -device virtio-scsi-pci,id=scsi0,{form}{disks}"
                    + f" -device virtio-net-pci,netdev=vlan1,mac=52:54:00:12:01:09,{form} -netdev vde,id=vlan1,sock=\"$QEMU_VDE_SOCKET_1\"",
                    name=name,
                )
                # The driver ends only the machines it knows, so a failing test would hang.
                driver.machines_qemu.append(machine)
                return machine

            def up(machine):
                machine.wait_for_unit("multi-user.target")
                machine.wait_for_unit("confined.service")
                machine.wait_for_open_port(80)
                assert machine.succeed("systemctl --failed --no-legend --plain") == ""
                assert machine.succeed("lsmod | wc -l").strip() == "1", "everything is built in"
                machine.succeed("mountpoint /mnt/volume", "swapon --noheadings | grep zram")
                # The peer may still hold a session with the machine before this one, and starts another after 15 seconds.
                peer.wait_until_succeeds("curl -fs --max-time 5 http://10.9.0.9/", timeout=60)

            def console(machine):
                """What the hoster's web console shows, and that its keyboard works."""
                machine.wait_for_text("login:")
                machine.send_chars("root\n")
                machine.wait_until_succeeds("pgrep -t tty1 bash")

            hetzner = server("hetzner", "disable-legacy=on", "virtio")
            hetzner.start(allow_reboot=True)
            up(hetzner)

            with subtest("nothing that module_blacklist refuses is built in"):
                refused = next(p for p in hetzner.succeed("cat /proc/cmdline").split() if p.startswith("module_blacklist="))
                builtin = hetzner.succeed("cat /run/booted-system/kernel-modules/lib/modules/*/modules.builtin").replace("-", "_")
                assert "/tun.ko" in builtin
                for module in refused.removeprefix("module_blacklist=").split(","):
                    assert f"/{module}.ko" not in builtin, module

            with subtest("an eBPF program sees packets before the firewall"):
                peer.succeed("ping -c 1 -W 5 192.168.1.9")
                hetzner.succeed(
                    "bpftool prog load /etc/drop-ping.o /sys/fs/bpf/drop-ping type xdp",
                    "bpftool net attach xdpgeneric pinned /sys/fs/bpf/drop-ping dev eth0",
                )
                peer.fail("ping -c 1 -W 2 192.168.1.9")
                peer.succeed("curl -fs --max-time 5 http://192.168.1.9/")
                hetzner.succeed("bpftool net detach xdpgeneric dev eth0")

            with subtest("the console and the power button"):
                console(hetzner)
                hetzner.send_monitor_command("system_powerdown")
                hetzner.wait_for_shutdown()
                hetzner.start(allow_reboot=True)
                up(hetzner)

            with subtest("a Volume attached and enlarged while the machine runs"):
                hetzner.send_monitor_command(f"drive_add 0 if=none,id=new,file={installer.state_dir}/empty2.qcow2,format=qcow2")
                hetzner.send_monitor_command("device_add scsi-hd,drive=new,bus=scsi0.0")
                hetzner.wait_until_succeeds("grep -qx 524288 /sys/block/sdc/size", timeout=30)
                hetzner.send_monitor_command("block_resize new 512M")
                hetzner.wait_until_succeeds("grep -qx 1048576 /sys/block/sdc/size", timeout=30)

            with subtest("the watchdog restarts a machine whose kernel hangs"):
                boot = hetzner.succeed("cat /proc/sys/kernel/random/boot_id")
                hetzner.succeed("sysctl kernel.panic=0")
                hetzner.execute("(sleep 1; echo c > /proc/sysrq-trigger) >&2 &", check_return=False)
                hetzner.connected = False
                up(hetzner)
                assert hetzner.succeed("cat /proc/sys/kernel/random/boot_id") != boot
            hetzner.shutdown()

            linode = server("linode", "disable-modern=on,disable-legacy=off", "std")
            linode.start(allow_reboot=True)
            up(linode)
            console(linode)
            linode.shutdown()
          '';
        };
    };
  };
}
