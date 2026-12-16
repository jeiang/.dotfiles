{self, ...}: {
  # Memory and power settings for running qwengine by hand on artemis.
  nixos.modules.workstation = {lib, ...}: {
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
