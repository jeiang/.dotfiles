{self, ...}: {
  flake.lib.qwenginePort = 8095;

  # qwengine runs by hand on artemis; these keep its files and its memory across reboots and load.
  nixos.modules.workstation = {lib, ...}: {
    # Model files and saved sessions for `qwengine serve --session-dir`.
    persistence.data.directories = ["qwengine"];

    boot = {
      # Huge pages only where asked for: qwengine marks its n-gram table and KV.
      kernelParams = ["transparent_hugepage=madvise"];
      # Reclaim page cache before swapping qwengine's table and KV to zram.
      kernel.sysctl."vm.swappiness" = lib.mkForce 10;
    };

    # The driver boots the dGPU below its maximum power cap, which qwengine runs at.
    services.udev.extraRules = ''
      ACTION=="add", SUBSYSTEM=="hwmon", KERNELS=="${self.lib.artemisDgpuPci.full}", ATTR{power1_cap}="340000000"
    '';
  };
}
